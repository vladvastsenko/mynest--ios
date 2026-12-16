import SwiftUI
import UniformTypeIdentifiers

struct NestScheduledBackupSettingsView: View {
    @Environment(\.locale) private var locale
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @EnvironmentObject private var scheduler: NestScheduledBackup
    @State private var householdID: UUID?
    @State private var cadence: NestScheduledBackupConfiguration.Cadence = .daily
    @State private var password = ""
    @State private var repeated = ""
    @State private var choose = false
    @State private var editing = false
    @State private var failed = false

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestScheduledBackup") }
    private func security(_ key: String) -> String { NestSecurityText.value(key, locale: locale) }

    var body: some View {
        Section(t("auto_backup_title")) {
            Text(t("auto_foreground")).font(.footnote).foregroundStyle(.secondary)
            if let info = scheduler.info {
                let name = store.households.first { $0.id == info.householdID }?.name ?? "—"
                Text(name)
                if let last = info.lastSuccess {
                    LabeledContent(t("auto_backup_last"), value: last.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(locale)))
                }
                Button(t("auto_backup_now")) {
                    scheduler.run(force: true, hasVerifiedPremium: { commerce.hasVerifiedPremium },
                                  householdExists: { id in store.households.contains { $0.id == id } },
                                  snapshot: { try store.backupData(householdID: $0) })
                }.disabled(!commerce.hasVerifiedPremium || scheduler.working || name == "—")
            }
            if scheduler.info != nil || scheduler.failed {
                Button(t("auto_backup_stop"), role: .destructive) {
                    do { try scheduler.disable(); failed = false } catch { failed = true }
                }
            }
            Button(t("auto_backup_folder")) {
                clear(); editing = true
            }.disabled(!commerce.hasVerifiedPremium || scheduler.working)
            if !commerce.hasVerifiedPremium { Text("Premium").font(.caption).foregroundStyle(.secondary) }
            if editing {
                Picker(NestText.value("households", locale: locale), selection: $householdID) {
                    Text("—").tag(UUID?.none)
                    ForEach(store.households) { household in Text(household.name).tag(Optional(household.id)) }
                }
                Picker(t("auto_backup_title"), selection: $cadence) {
                    Text(t("auto_daily")).tag(NestScheduledBackupConfiguration.Cadence.daily)
                    Text(t("auto_weekly")).tag(NestScheduledBackupConfiguration.Cadence.weekly)
                }
                SecureField(security("sec_password"), text: $password).textContentType(.newPassword)
                SecureField(security("backup_repeat"), text: $repeated).textContentType(.newPassword)
                Text(security("sec_password_hint")).font(.footnote).foregroundStyle(.secondary)
                Button(t("auto_backup_folder")) { choose = true }
                    .disabled(householdID == nil || password.count < 4 || password != repeated || !commerce.hasVerifiedPremium)
                Button(security("cancel"), role: .cancel) { clear() }
            }
            if scheduler.working { ProgressView() }
            if failed || scheduler.failed { Text(security("sec_backup_failed")).font(.footnote) }
        }
        .onAppear { scheduler.reload() }
        .fileImporter(isPresented: $choose, allowedContentTypes: [.folder]) { result in
            defer { clear() }
            guard let householdID, store.households.contains(where: { $0.id == householdID }) else { return }
            do {
                try scheduler.configure(folder: result.get(), householdID: householdID, cadence: cadence,
                                        password: password, hasVerifiedPremium: commerce.hasVerifiedPremium)
                failed = false
            } catch { failed = true }
        }
    }

    private func clear() {
        householdID = nil
        password = ""
        repeated = ""
        editing = false
    }
}
