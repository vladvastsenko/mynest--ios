import SwiftUI

@main
struct MyNestApp: App {
    @StateObject private var launch = NestDataLaunch()
    @StateObject private var commerce = NestCommerce()
    @StateObject private var scheduledBackup = NestScheduledBackup()
    var body: some Scene {
        WindowGroup { NestLaunchRoot().environmentObject(launch).environmentObject(commerce).environmentObject(scheduledBackup) }
    }
}

@MainActor
private final class NestDataLaunch: ObservableObject {
    @Published private(set) var store: NestStore?
    @Published private(set) var failed = false
    func open() {
        guard store == nil else { return }
        NestDocumentIO.sweepAgedShareLeases()
        do { store = try NestStore(); failed = false }
        catch { failed = true }
    }
}

private struct NestLaunchRoot: View {
    @EnvironmentObject private var launch: NestDataLaunch

    var body: some View {
        Group {
            if let store = launch.store {
                NestRoot().environmentObject(store)
            } else if launch.failed {
                VStack(spacing: 16) {
                    Image(systemName: "lock.trianglebadge.exclamationmark").font(.largeTitle).accessibilityHidden(true)
                    Text("database_unavailable")
                    Button("retry", action: launch.open).buttonStyle(.borderedProminent)
                }
                .padding()
            } else {
                ProgressView()
            }
        }
        .task { if !launch.failed { launch.open() } }
    }

}

private struct NestRoot: View {
    @EnvironmentObject private var store: NestStore
    @State private var greetingVisible = true
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var systemScheme
    @EnvironmentObject private var commerce: NestCommerce
    @EnvironmentObject private var scheduledBackup: NestScheduledBackup

    var body: some View {
        let locale = Locale(identifier: (store.settings.language ?? NestText.suggested) + "_" + store.settings.country)
        let appearance = NestAppearance.effective(store.settings.theme, premium: commerce.isPremium)
        let accent = appearance.colors(systemDark: systemScheme == .dark).accent
        NestPrivacyGate { entry }
            .environmentObject(commerce)
            .environment(\.locale, locale)
            .task {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-test-bypass-work-gate") { commerce.debugPlan = .premium }
                #endif
                commerce.start()
                if scene == .active { catchUpBackup() }
            }
            .task(id: store.reminderRecords) { await updateReminders(locale) }
            .onChange(of: store.settings.language) { _, _ in Task { await updateReminders(locale) } }
            .onChange(of: scene) { _, phase in
                guard phase == .active else { scheduledBackup.pause(); return }
                Task { await commerce.refresh(); catchUpBackup(); await updateReminders(locale) }
            }
            .onChange(of: commerce.hasVerifiedPremium) { _, verified in
                if verified && scene == .active { catchUpBackup() }
                if !verified { scheduledBackup.pause() }
            }
            .tint(accent)
            .preferredColorScheme(appearance.colorScheme)
            .animation(.easeInOut(duration: 0.2), value: greetingVisible)
    }

    private func catchUpBackup() {
        guard scene == .active else { return }
        scheduledBackup.reload()
        scheduledBackup.run(hasVerifiedPremium: { commerce.hasVerifiedPremium },
                            householdExists: { id in store.households.contains { $0.id == id } },
                            snapshot: { try store.backupData(householdID: $0) })
    }

    private func updateReminders(_ locale: Locale) async {
        let local = NestText.value("calendar_reminder", locale: locale, table: "NestAgenda")
        await NestReminderScheduler.shared.reconcile(NestReminder.build(from: store.reminderRecords), message: local,
                                                      stockMessage: NestText.value("stock_alert", locale: locale, table: "NestAgenda"))
    }

    @ViewBuilder private var entry: some View {
        if store.settings.language == nil {
            NestWelcome(firstUse: true) { greetingVisible = false }
        } else if greetingVisible {
            NestWelcome(firstUse: false) {}
                .task {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--skip-greeting") { greetingVisible = false; return }
                    #endif
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { greetingVisible = false }
                }
        } else {
            NestHome()
        }
    }
}

private struct NestWelcome: View {
    @EnvironmentObject private var store: NestStore
    @State private var language = NestText.suggested
    @State private var failed = false
    let firstUse: Bool
    var continued: () -> Void
    private let cream = Color(red: 1, green: 0.953, blue: 0.886)
    private let forest = Color(red: 0.188, green: 0.286, blue: 0.235)

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height && firstUse {
                HStack(spacing: 16) {
                    artwork.frame(maxWidth: geo.size.width * 0.54)
                    ScrollView { details.frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxWidth: 450)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack { if !firstUse { greeting }; artwork; if firstUse { details } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(cream.ignoresSafeArea())
        .foregroundStyle(forest)
        .preferredColorScheme(.light)
        .alert("save_failed", isPresented: $failed) { Button("cancel", role: .cancel) {} }
    }

    private var artwork: some View {
        Image("NestWelcome")
            .resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(NestText.value("choose_language", locale: Locale(identifier: language))).font(.title2.bold())
            Picker("language", selection: $language) {
                ForEach(NestText.languages, id: \.self) { Text(NestText.label($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("onboardingLanguage")
            Button {
                do { let code = language; try store.updateSettings { $0.language = code }; continued() }
                catch { failed = true }
            } label: {
                Text(NestText.value("continue_action", locale: Locale(identifier: language)))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("onboardingContinue")
        }.padding(24)
    }

    private var greeting: some View {
        let hour = Calendar.current.component(.hour, from: .now)
        let code = store.settings.language ?? NestText.suggested
        let key = hour < 12 ? "morning" : (hour < 18 ? "afternoon" : "evening")
        let value = NestText.value(key, locale: Locale(identifier: code))
        let name = store.settings.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return Text(name.isEmpty ? value : "\(value), \(name)").font(.title.bold())
            .multilineTextAlignment(.center).padding(20)
    }
}
