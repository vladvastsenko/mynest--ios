import Combine
import Foundation
import Network
import Security
import StoreKit

/// No fake defaults: production offer IDs belong in App Store Connect and Info.plist.
struct NestCommerceConfiguration: Sendable {
    let productIDs: Set<String>
    init(productIDs: Set<String>) {
        self.productIDs = Set(productIDs.filter { !$0.isEmpty && !$0.hasPrefix("$(") })
    }

    static var bundled: Self {
        Self(productIDs: Set(Bundle.main.object(forInfoDictionaryKey: "MyNestSubscriptionProductIDs") as? [String] ?? []))
    }
}

struct NestPremiumLease: Codable, Equatable {
    static let offlineDuration: TimeInterval = 7 * 24 * 60 * 60
    let productID: String
    let verifiedAt: Date
    let expiry: Date
    let uptime: TimeInterval

    func valid(now: Date, currentUptime: TimeInterval) -> Bool {
        let age = now.timeIntervalSince(verifiedAt)
        guard age >= 0, age < Self.offlineDuration, now < expiry else { return false }
        let monotonicAge = currentUptime - uptime
        // Only compare monotonic timestamps when wall and monotonic describe the same boot.
        if currentUptime >= uptime, abs(monotonicAge - age) <= 120 {
            return monotonicAge < Self.offlineDuration
        }
        // A reboot may reset uptime; never let a rollback before verification revive access.
        return monotonicAge < 0 || currentUptime - age < uptime - 120
    }
}

enum NestStoreReview {
    static func canRevokeLease(configured: Set<String>, checked: Set<String>, verifiedStatuses: Bool) -> Bool {
        !configured.isEmpty && checked == configured && verifiedStatuses
    }
}

private struct NestLeaseVault {
    let service = "fi.vladi.mynest.storekit"
    let account = "verified-subscription-v1"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    func read() -> NestPremiumLease? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data else { return nil }
        return try? JSONDecoder().decode(NestPremiumLease.self, from: bytes)
    }
    func write(_ value: NestPremiumLease) {
        guard let bytes = try? JSONEncoder().encode(value) else { return }
        let values = [kSecValueData as String: bytes]
        let result = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = bytes
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }
    func clear() { SecItemDelete(query as CFDictionary) }
}

@MainActor
final class NestCommerce: ObservableObject {
    enum Issue: String {
        case unavailable = "commerce_unavailable"
        case couldNotVerify = "commerce_unverified"
        case couldNotRestore = "commerce_restore_error"
        case noPurchase = "commerce_no_purchase"
    }

    let configuration: NestCommerceConfiguration
    @Published private(set) var products: [Product] = []
    @Published private(set) var verifiedPremium = false
    @Published private(set) var internetAvailable = false
    @Published private(set) var pendingPurchase = false
    @Published private(set) var busy = false
    @Published private(set) var issue: Issue?
    #if DEBUG
    enum DebugPlan: String, CaseIterable {
        case store, free, premium
        var titleKey: String { "commerce_debug_" + rawValue }
    }
    @Published var debugPlan: DebugPlan = .store
    #endif

    private let vault = NestLeaseVault()
    private var monitor: NWPathMonitor?
    private var watcher: Task<Void, Never>?
    private var lease: NestPremiumLease?
    private var refreshing = false
    private var accessExpiry: Task<Void, Never>?
    private var statusRevision: UInt64 = 0

    init(configuration: NestCommerceConfiguration = .bundled) {
        self.configuration = configuration
        lease = vault.read().flatMap { configuration.productIDs.contains($0.productID) ? $0 : nil }
        verifiedPremium = lease?.valid(now: Date(), currentUptime: ProcessInfo.processInfo.systemUptime) ?? false
    }

    var hasVerifiedPremium: Bool { verifiedPremium }
    var isPremium: Bool {
        #if DEBUG
        if debugPlan != .store { return debugPlan == .premium }
        #endif
        return verifiedPremium
    }
    var canWork: Bool { isPremium || internetAvailable }
    var canManage: Bool { verifiedPremium || pendingPurchase }
    var configured: Bool { !configuration.productIDs.isEmpty }

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.monitor != nil else { return }
                self.internetAvailable = connected
                self.applyLease()
                if connected { await self.refresh() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "fi.vladi.mynest.network"))
        watcher = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard let self, !Task.isCancelled else { break }
                await self.processUpdate(result)
            }
        }
        applyLease()
    }

    func stop() {
        watcher?.cancel(); watcher = nil
        monitor?.cancel(); monitor = nil
        accessExpiry?.cancel(); accessExpiry = nil
    }

    func clearIssue() { issue = nil }

    func refresh() async {
        applyLease()
        guard configured, internetAvailable, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let revision = statusRevision
        do {
            let offerings = try await Product.products(for: configuration.productIDs)
                .filter { $0.type == .autoRenewable }.sorted { $0.id < $1.id }
            products = offerings
            var best: (String, Date)?
            var checkedGroups = Set<String>()
            var checkedProducts = Set<String>()
            var verifiedStatuses = true
            for offer in offerings {
                guard let info = offer.subscription else { continue }
                if !checkedGroups.insert(info.subscriptionGroupID).inserted {
                    checkedProducts.insert(offer.id)
                    continue
                }
                let statuses = try await info.status
                checkedProducts.insert(offer.id)
                for status in statuses {
                    guard case .verified(let transaction) = status.transaction,
                          case .verified(let renewal) = status.renewalInfo else {
                        // An unverifiable status is not proof the user's subscription ended.
                        verifiedStatuses = false
                        continue
                    }
                    guard configuration.productIDs.contains(transaction.productID),
                          transaction.revocationDate == nil, !transaction.isUpgraded else { continue }
                    let end: Date?
                    if status.state == .subscribed { end = transaction.expirationDate }
                    else if status.state == .inGracePeriod { end = renewal.gracePeriodExpirationDate }
                    else { end = nil }
                    if let end, end > Date(), best.map({ $0.1 < end }) ?? true {
                        best = (transaction.productID, end)
                    }
                }
            }
            guard internetAvailable, revision == statusRevision else { return }
            if let best { grant(best.0, expiry: best.1); pendingPurchase = false }
            else if NestStoreReview.canRevokeLease(configured: configuration.productIDs,
                                                    checked: checkedProducts, verifiedStatuses: verifiedStatuses) {
                revoke()
                if issue == .couldNotVerify || issue == .unavailable { issue = nil }
            } else {
                // Incomplete catalog or unverifiable data preserves the existing bounded lease.
                issue = verifiedStatuses ? .unavailable : .couldNotVerify
            }
        } catch {
            // A failed StoreKit request isn't authoritative; don't revoke a verified offline lease.
            if products.isEmpty { issue = .unavailable }
        }
    }

    func purchase(_ product: Product) async {
        guard configuration.productIDs.contains(product.id), internetAvailable, !busy, !isPremium, !pendingPurchase else { return }
        #if DEBUG
        guard debugPlan == .store else { return }
        #endif
        busy = true
        issue = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                await processUpdate(result)
            case .pending:
                pendingPurchase = true
            case .userCancelled:
                break
            @unknown default:
                issue = .unavailable
            }
        } catch { issue = .unavailable }
    }

    func restore() async {
        guard configured, !busy, internetAvailable else { return }
        busy = true
        issue = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            for await result in StoreKit.Transaction.currentEntitlements {
                guard case .verified(let transaction) = result,
                      configuration.productIDs.contains(transaction.productID) else { continue }
                await processUpdate(result, refreshAfter: false)
            }
            await refresh()
            if !verifiedPremium, issue == nil { issue = .noPurchase }
        } catch { issue = .couldNotRestore }
    }

    private func processUpdate(_ result: VerificationResult<StoreKit.Transaction>, refreshAfter: Bool = true) async {
        guard case .verified(let transaction) = result else { issue = .couldNotVerify; return }
        guard configuration.productIDs.contains(transaction.productID) else { return }
        statusRevision &+= 1
        if transaction.revocationDate != nil || transaction.isUpgraded {
            if lease?.productID == transaction.productID { revoke() }
        } else if let end = transaction.expirationDate, end > Date(), internetAvailable {
            grant(transaction.productID, expiry: end)
            pendingPurchase = false
        }
        await transaction.finish()
        if refreshAfter { await refresh() }
    }

    private func grant(_ productID: String, expiry: Date) {
        let value = NestPremiumLease(productID: productID, verifiedAt: Date(), expiry: expiry, uptime: ProcessInfo.processInfo.systemUptime)
        lease = value
        vault.write(value)
        applyLease()
    }
    private func revoke() {
        lease = nil
        vault.clear()
        applyLease()
    }
    private func applyLease() {
        accessExpiry?.cancel(); accessExpiry = nil
        let now = Date()
        verifiedPremium = lease?.valid(now: now, currentUptime: ProcessInfo.processInfo.systemUptime) ?? false
        if let lease, verifiedPremium {
            let end = min(lease.expiry, lease.verifiedAt.addingTimeInterval(NestPremiumLease.offlineDuration))
            let nanos = UInt64(max(0, end.timeIntervalSince(now)) * 1_000_000_000)
            accessExpiry = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: nanos) } catch { return }
                guard let self else { return }
                self.applyLease()
                if self.internetAvailable { await self.refresh() }
            }
        }
    }
}
