import Foundation
import SwiftUI
import UIKit

#if MYNEST_ENABLE_ADS
import GoogleMobileAds
import UserMessagingPlatform
#endif

/// Pure, SDK-free rules. Counts actual navigation returns, never launch or editor transitions.
struct NestAdReturnPolicy {
    private(set) var count = 0
    private(set) var lastPresentation: TimeInterval
    init(startedAt: TimeInterval) { lastPresentation = startedAt }

    mutating func recordReturn() { count = min(count + 1, 20) }

    func mayPresent(now: TimeInterval, adReady: Bool) -> Bool {
        count >= 20 && now - lastPresentation >= 5 * 60 && adReady
    }

    mutating func presented(now: TimeInterval) {
        count = 0
        lastPresentation = now
    }
}

struct NestAdContext: Equatable {
    let verifiedFree: Bool
    let network: Bool
    let cleanHome: Bool
    let foreground: Bool
    var acceptingAds: Bool { verifiedFree && network && foreground }
    var mayPresent: Bool { acceptingAds && cleanHome }
}

@MainActor
final class NestAds: NSObject, ObservableObject {
    @Published private(set) var ready = false
    @Published private(set) var privacyRequired = false
    @Published private(set) var showingPrivacy = false
    @Published private(set) var privacyFormFailed = false
    private var context = NestAdContext(verifiedFree: false, network: false, cleanHome: false, foreground: false)
    private var policy = NestAdReturnPolicy(startedAt: ProcessInfo.processInfo.systemUptime)
    weak var anchor: UIViewController?

    #if MYNEST_ENABLE_ADS
    private let config = NestAdIDs.load()
    private var generation = 0
    private var gathering = false
    private var initializationComplete = false
    private var initializing = false
    private var consentCycleComplete = false
    private var loadingInterstitial = false
    private var interstitial: InterstitialAd?
    private var presentedAd: InterstitialAd?
    private var interstitialLoadedAt: TimeInterval?
    private var lastConsentAttempt: TimeInterval?
    #endif

    func update(_ next: NestAdContext) async {
        let previouslyAllowed = context.acceptingAds
        context = next
        #if MYNEST_ENABLE_ADS
        if !next.acceptingAds {
            if previouslyAllowed {
                generation += 1
                consentCycleComplete = false
                lastConsentAttempt = nil
            }
            ready = false
            interstitial = nil
            interstitialLoadedAt = nil
            return
        }
        guard next.mayPresent, config != nil, !gathering, !showingPrivacy else { return }
        if consentCycleComplete {
            activateAfterConsent()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let attempt = lastConsentAttempt, now - attempt < 30 { return }
        let generation = self.generation
        gathering = true
        lastConsentAttempt = now
        defer { gathering = false }
        do {
            try await updateConsentInformation()
            guard self.generation == generation, context.mayPresent, let host = presenter(allowSettingsSheet: false) else {
                lastConsentAttempt = nil
                return
            }
            privacyRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
            try await ConsentForm.loadAndPresentIfRequired(from: host)
            guard self.generation == generation, context.acceptingAds else { return }
            privacyRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
            consentCycleComplete = true
            activateAfterConsent()
        } catch {
            // Fail closed on consent errors; normal Free work remains independent of ad fill.
            ready = false
            interstitial = nil
        }
        #endif
    }

    func returnedFromModule() {
        #if MYNEST_ENABLE_ADS
        guard context.mayPresent, ready, ConsentInformation.shared.canRequestAds, !showingPrivacy else { return }
        let now = ProcessInfo.processInfo.systemUptime
        policy.recordReturn()
        if let loaded = interstitialLoadedAt, now - loaded >= 50 * 60 {
            interstitial = nil
            interstitialLoadedAt = nil
        }
        guard policy.mayPresent(now: now, adReady: interstitial != nil),
              presentedAd == nil, let ad = interstitial, let host = presenter(allowSettingsSheet: false) else {
            preloadIfNeeded()
            return
        }
        interstitial = nil
        interstitialLoadedAt = nil
        do {
            try ad.canPresent(from: host)
            presentedAd = ad
            ad.fullScreenContentDelegate = self
            ad.present(from: host)
        } catch { preloadIfNeeded() }
        #endif
    }

    func openPrivacyOptions() async {
        #if MYNEST_ENABLE_ADS
        guard context.network, context.foreground, privacyRequired, !showingPrivacy, !gathering,
              let host = presenter(allowSettingsSheet: true) else { return }
        showingPrivacy = true
        ready = false
        privacyFormFailed = false
        interstitial = nil
        interstitialLoadedAt = nil
        generation += 1
        consentCycleComplete = false
        defer { showingPrivacy = false }
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: host)
            privacyRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
            consentCycleComplete = true
            if context.acceptingAds { activateAfterConsent() }
        } catch { privacyFormFailed = true }
        #endif
    }

    func clearPrivacyError() { privacyFormFailed = false }

    #if MYNEST_ENABLE_ADS
    var bannerUnitID: String? { ready && context.mayPresent && ConsentInformation.shared.canRequestAds ? config?.banner : nil }

    private func updateConsentInformation() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters()) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    private func activateAfterConsent() {
        guard context.acceptingAds, consentCycleComplete, ConsentInformation.shared.canRequestAds else { return }
        if initializationComplete {
            ready = true
            preloadIfNeeded()
        } else if !initializing {
            initializing = true
            let mobileAds = MobileAds.shared
            mobileAds.disableMediationInitialization()
            mobileAds.disableSDKCrashReporting()
            mobileAds.requestConfiguration.publisherPrivacyPersonalizationState = .disabled
            mobileAds.requestConfiguration.coarseLocationCollectionEnabled = false
            Task { @MainActor [weak self] in
                _ = await mobileAds.start()
                guard let self else { return }
                self.initializing = false
                self.initializationComplete = true
                self.activateAfterConsent()
            }
        }
    }

    private func preloadIfNeeded() {
        guard context.mayPresent, ready, ConsentInformation.shared.canRequestAds, !showingPrivacy,
              !loadingInterstitial, interstitial == nil, presentedAd == nil, let unit = config?.interstitial else { return }
        let expected = generation
        loadingInterstitial = true
        Task { @MainActor [weak self] in
            let result = try? await InterstitialAd.load(with: unit, request: Request())
            guard let self else { return }
            self.loadingInterstitial = false
            if self.generation == expected, self.context.acceptingAds, self.ready, let result {
                self.interstitial = result
                self.interstitialLoadedAt = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    private func presenter(allowSettingsSheet: Bool) -> UIViewController? {
        guard let window = anchor?.viewIfLoaded?.window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive, let root = window.rootViewController else { return nil }
        if !allowSettingsSheet {
            guard root.presentedViewController == nil, root.transitionCoordinator == nil else { return nil }
            return root
        }
        var host = root
        while let child = host.presentedViewController {
            guard !child.isBeingDismissed, !child.isBeingPresented else { return nil }
            host = child
        }
        return host
    }
    #endif
}

#if MYNEST_ENABLE_ADS
@MainActor
extension NestAds: FullScreenContentDelegate {
    func adWillPresentFullScreenContent(_ ad: any FullScreenPresentingAd) {
        policy.presented(now: ProcessInfo.processInfo.systemUptime)
    }
    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        presentedAd = nil
        preloadIfNeeded()
    }
    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) {
        presentedAd = nil
        preloadIfNeeded()
    }
}

private struct NestAdIDs {
    let banner: String?
    let interstitial: String?

    static func load(bundle: Bundle = .main) -> Self? {
        func text(_ key: String) -> String? { bundle.object(forInfoDictionaryKey: key) as? String }
        func valid(_ value: String?, _ kind: String) -> String? {
            guard let value, value.range(of: "^ca-app-pub-[0-9]{16}" + kind + "[0-9]{10}$", options: .regularExpression) != nil else { return nil }
            #if DEBUG
            guard value.hasPrefix("ca-app-pub-3940256099942544") else { return nil }
            #else
            guard !value.hasPrefix("ca-app-pub-3940256099942544") else { return nil }
            #endif
            return value
        }
        guard valid(text("GADApplicationIdentifier"), "~") != nil else { return nil }
        let banner = valid(text("MyNestAdBannerUnitID"), "/")
        let interstitial = valid(text("MyNestAdInterstitialUnitID"), "/")
        guard banner != nil || interstitial != nil else { return nil }
        return Self(banner: banner, interstitial: interstitial)
    }
}
#endif

/// Resolves only the window containing this Home; never presents onto another iPad scene.
struct NestAdsAnchor: UIViewControllerRepresentable {
    let ads: NestAds
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        ads.anchor = controller
        return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

struct NestAdsBanner: View {
    @ObservedObject var ads: NestAds
    let availableWidth: CGFloat

    var body: some View {
        #if MYNEST_ENABLE_ADS
        if let unit = ads.bannerUnitID, availableWidth >= 200 {
            let size = largeAnchoredAdaptiveBanner(width: min(availableWidth, 700).rounded(.down))
            NestSDKBanner(unit: unit, size: size)
                .id(String(describing: size.size))
                .frame(width: size.size.width, height: size.size.height)
                .frame(maxWidth: .infinity)
        }
        #else
        EmptyView()
        #endif
    }
}

#if MYNEST_ENABLE_ADS
private struct NestSDKBanner: UIViewRepresentable {
    let unit: String
    let size: AdSize
    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: size)
        banner.adUnitID = unit
        banner.load(Request())
        return banner
    }
    func updateUIView(_ banner: BannerView, context: Context) {}
}
#endif
