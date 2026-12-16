import Combine
import Foundation
import LocalAuthentication
import Security
import SwiftUI

enum NestSecurityText {
    static func value(_ key: String, locale: Locale) -> String {
        NestText.value(key, locale: locale, table: "NestSecurity")
    }
}

enum NestSecurity {
    static let lockRequested = Notification.Name("fi.vladi.mynest.lockRequested")
    static let lockPreference = "security.appLockEnabled"

    @MainActor static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var availableError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &availableError) else { return false }
        do { return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) }
        catch { return false }
    }
}

enum NestKeychain {
    struct Failure: Error { let status: OSStatus }

    static func secret(account: String, service: String = "fi.vladi.mynest.local") throws -> Data? {
        var query = attributes(account: account, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard let data = item as? Data else { throw Failure(status: errSecDecode) }
        return data
    }

    static func save(_ bytes: Data, account: String, service: String = "fi.vladi.mynest.local") throws {
        let query = attributes(account: account, service: service)
        let data = [kSecValueData as String: bytes]
        var status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            var fields = query
            fields[kSecValueData as String] = bytes
            fields[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(fields as CFDictionary, nil)
            if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, data as CFDictionary) }
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func remove(account: String, service: String = "fi.vladi.mynest.local") throws {
        let status = SecItemDelete(attributes(account: account, service: service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private static func attributes(account: String, service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
         kSecAttrService as String: service, kSecAttrSynchronizable as String: false]
    }
}

struct NestPrivacyGate<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @AppStorage(NestSecurity.lockPreference) private var enabled = false
    @State private var unlocked = false
    @State private var authenticating = false
    @State private var unavailable = false
    @State private var backgroundGeneration = 0
    @ViewBuilder var content: () -> Content

    private var requiresUnlock: Bool { enabled && !unlocked }
    private var covered: Bool { scenePhase != .active || requiresUnlock }

    var body: some View {
        ZStack {
            if !requiresUnlock {
                content().accessibilityHidden(covered).allowsHitTesting(!covered)
            }
            if covered {
                ZStack {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                    VStack(spacing: 18) {
                        Image(systemName: "lock.shield").font(.largeTitle).accessibilityHidden(true)
                        Text(NestSecurityText.value("sec_locked", locale: locale)).font(.title.bold())
                        if scenePhase == .active && requiresUnlock {
                            Button(NestSecurityText.value("sec_unlock", locale: locale)) { Task { await unlock() } }
                                .buttonStyle(.borderedProminent).disabled(authenticating)
                                .accessibilityIdentifier("privacyUnlock")
                            if unavailable {
                                Text(NestSecurityText.value("sec_auth_failed", locale: locale))
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }.padding()
                }
                .accessibilityAddTraits(.isModal)
            }
        }
        .transaction { if requiresUnlock { $0.disablesAnimations = true } }
        .background(
            NestWindowSnapshotCover(
                swiftUISceneActive: scenePhase == .active, lockEnabled: enabled,
                protectedContentMounted: !requiresUnlock, onBackground: lock
            )
            .allowsHitTesting(false)
        )
        .onChange(of: scenePhase) { phase in
            if phase == .background && enabled { lock() }
        }
        .onChange(of: enabled) { newValue in
            if !newValue { unlocked = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NestSecurity.lockRequested)) { _ in
            lock()
        }
    }

    @MainActor private func lock() {
        backgroundGeneration &+= 1
        unlocked = false
        unavailable = false
    }

    @MainActor private func unlock() async {
        guard !authenticating else { return }
        authenticating = true
        unavailable = false
        let generation = backgroundGeneration
        let allowed = await NestSecurity.authenticate(reason: NestSecurityText.value("sec_locked", locale: locale))
        defer { authenticating = false }
        guard generation == backgroundGeneration else { return }
        unlocked = allowed
        unavailable = !allowed
    }
}

struct NestSecuritySettingsView: View {
    @Environment(\.locale) private var locale
    @AppStorage(NestSecurity.lockPreference) private var enabled = false
    @State private var checking = false
    @State private var unavailable = false

    var body: some View {
        Section(NestSecurityText.value("sec_access", locale: locale)) {
            Toggle(NestSecurityText.value("sec_biometric", locale: locale), isOn: Binding(get: { enabled }, set: change))
                .disabled(checking)
            Text(NestSecurityText.value("sec_apple_hint", locale: locale))
                .font(.footnote).foregroundStyle(.secondary)
            if enabled {
                Text(NestSecurityText.value("sec_draft_lock_hint", locale: locale))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(NestSecurityText.value("sec_lock_now", locale: locale)) {
                    NotificationCenter.default.post(name: NestSecurity.lockRequested, object: nil)
                }
                .disabled(checking)
            }
            if unavailable {
                Text(NestSecurityText.value("sec_auth_failed", locale: locale)).foregroundStyle(.secondary)
            }
        }
    }

    @MainActor private func change(_ value: Bool) {
        guard !checking else { return }
        checking = true
        unavailable = false
        Task {
            let reason = NestSecurityText.value("sec_biometric", locale: locale)
            let confirmed = await NestSecurity.authenticate(reason: reason)
            if confirmed { enabled = value }
            unavailable = !confirmed
            checking = false
        }
    }
}
