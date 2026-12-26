import SwiftUI

struct NestHome: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @State private var showSettings = false
    @State private var search = ""

    var body: some View {
        let palette = NestAppearance.effective(store.settings.theme, premium: commerce.isPremium)
            .colors(systemDark: colorScheme == .dark)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        Image("NestBrand").resizable().scaledToFit().frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(verbatim: "MyNest").font(.largeTitle.weight(.bold)).foregroundStyle(palette.text)
                            Text("tagline").foregroundStyle(.secondary)
                        }
                    }
                    if !commerce.canWork {
                        Label(NestText.value("free_needs_internet", locale: locale),
                              systemImage: "wifi.slash")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                    NestHomeCalendar()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                        ForEach(shownModules) { module in
                            NavigationLink(value: module) {
                                VStack(alignment: .leading, spacing: 10) {
                                    if let asset = module.asset {
                                        Image("Section-" + asset).resizable().scaledToFit()
                                            .frame(width: 54, height: 54).accessibilityHidden(true)
                                    } else {
                                        Image(systemName: "calendar").font(.largeTitle)
                                            .frame(width: 54, height: 54).accessibilityHidden(true)
                                    }
                                    Text(NestText.value(module.key, locale: locale)).font(.headline)
                                }
                                .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                                .padding(12)
                                .foregroundStyle(palette.text)
                                .background(palette.panel, in: RoundedRectangle(cornerRadius: 18))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18).strokeBorder(palette.text.opacity(0.10))
                                        .allowsHitTesting(false)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home-module-\(module.rawValue)")
                        }
                    }
                }.frame(maxWidth: 1000).padding(20).frame(maxWidth: .infinity)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("my_home")
            .toolbarBackground(palette.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Label("settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("homeSettings")
                }
            }
            .searchable(text: $search, prompt: Text("search"))
            .navigationDestination(for: NestModule.self, destination: destination)
            .sheet(isPresented: $showSettings) { NavigationStack { NestSettingsView() } }
        }
    }

    private var shownModules: [NestModule] {
        let ordered = store.settings.dashboard + NestModule.homeOrder.filter { !store.settings.dashboard.contains($0) }
        return ordered.filter {
            $0 != .calendar && !store.settings.hidden.contains($0)
                && (search.isEmpty || NestText.value($0.key, locale: locale).localizedCaseInsensitiveContains(search))
        }
    }

    @ViewBuilder private func destination(_ module: NestModule) -> some View {
        if !commerce.canWork && module != .subscriptions {
            List {
                Label(NestText.value("free_needs_internet", locale: locale), systemImage: "wifi.slash")
                NavigationLink("module.subscriptions") { NestSubscriptionsView() }
            }
            .navigationTitle(NestText.value(module.key, locale: locale))
        } else {
            moduleView(module)
        }
    }

    @ViewBuilder private func moduleView(_ module: NestModule) -> some View {
        switch module {
        case .calendar: NestCalendarView()
        case .subscriptions: NestSubscriptionsView()
        case .documents: DocumentModuleView()
        case .shopping, .expenses, .income, .utilities: FinanceModuleView(module: module)
        case .belongings, .transport, .stock, .maintenance, .medicine, .pets: HouseholdModuleView(module: module)
        }
    }
}

struct NestSettingsView: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var developerLinkFailed = false
    @State private var name = ""
    @State private var failed = false
    @State private var eraseOpen = false
    @State private var householdEditor = false
    @State private var householdName = ""
    @State private var householdDelete: NestHousehold?
    @State private var remindersFailed = false

    var body: some View {
        fatalAlerts(profileAlerts(settingsForm))
    }

    private var settingsForm: some View {
        Form {
            appearance
            dashboard
            profiles
            NestSecuritySettingsView()
            NestBackupSettingsView(export: store.backupData, prepareRestore: store.prepareBackupRestore,
                                   validate: store.validateBackup,
                                   canExport: commerce.isPremium, canRestore: commerce.canWork)
            notifications
            help
            Section("local_only") {
                Button("eraseAll", role: .destructive) { eraseOpen = true }
            }
            Section {
                Button {
                    if let url = URL(string: "https://vladi.fi/") {
                        openURL(url) { accepted in developerLinkFailed = !accepted }
                    }
                } label: {
                    Text(verbatim: "VLADI Mobile Tools & Vision · vladi.fi")
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
                .accessibilityIdentifier("developerWebsite")
                if developerLinkFailed {
                    Text(verbatim: "https://vladi.fi/").textSelection(.enabled)
                }
            }
        }
        .navigationTitle("settings")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { dismiss() } } }
        .onAppear { name = store.settings.userName }
    }

    private var appearance: some View {
        Section("settings") {
            TextField("name", text: $name)
                .textContentType(.givenName)
                .onChange(of: name) { _, value in save { $0.userName = value } }
            Picker("language", selection: setting(\.language, fallback: NestText.suggested)) {
                ForEach(NestText.languages, id: \.self) { Text(NestText.label($0)).tag($0) }
            }
            Picker("theme", selection: themeSelection) {
                ForEach(themeOptions, id: \.rawValue) { value in Text(value.label(locale: locale)).tag(value.rawValue) }
            }
            Picker("currency", selection: setting(\.currency)) {
                ForEach(NSLocale.isoCurrencyCodes, id: \.self) { Text($0).tag($0) }
            }
            countryPicker
            Picker("units", selection: setting(\.units)) {
                ForEach(["metric", "imperial"], id: \.self) { Text(NestText.value($0, locale: locale)).tag($0) }
            }
        }
    }

    private var countryPicker: some View {
        let binding = setting(\.country)
        let codes: [String] = Locale.Region.isoRegions.map { $0.identifier }.filter { $0.count == 2 }.sorted()
        return Picker("country", selection: binding) {
            ForEach(codes, id: \.self) { code in
                Text(locale.localizedString(forRegionCode: code) ?? code).tag(code)
            }
        }
    }

    private var dashboard: some View {
        Section("dashboard_settings") {
            ForEach(store.settings.dashboard.filter { $0 != .calendar }) { module in
                HStack {
                    Toggle(NestText.value(module.key, locale: locale), isOn: Binding(
                        get: { !store.settings.hidden.contains(module) },
                        set: { shown in save { if shown { $0.hidden.remove(module) } else { $0.hidden.insert(module) } } }
                    ))
                    orderButton(module, amount: -1, icon: "chevron.up", label: "move_up")
                    orderButton(module, amount: 1, icon: "chevron.down", label: "move_down")
                }
            }
            Button("reset_layout") { save { $0.dashboard = NestModule.homeOrder; $0.hidden = [] } }
        }
    }

    private var notifications: some View {
        Section {
            Button(NestText.value("agenda_enable_notifications", locale: locale, table: "NestAgenda")) {
                Task {
                    do {
                        if try await NestReminderScheduler.shared.requestAuthorization() {
                            await NestReminderScheduler.shared.reconcile(
                                NestReminder.build(from: store.reminderRecords),
                                message: NestText.value("calendar_reminder", locale: locale, table: "NestAgenda")
                            )
                        } else { remindersFailed = true }
                    } catch { remindersFailed = true }
                }
            }
        }
    }

    private func profileAlerts<V: View>(_ view: V) -> some View {
        view
        .alert("addHousehold", isPresented: $householdEditor) {
            TextField("name", text: $householdName)
            Button("save") {
                do {
                    let profile = NestHousehold(name: householdName)
                    try store.saveHousehold(profile)
                    try store.selectHousehold(profile.id)
                } catch { failed = true }
            }
            Button("cancel", role: .cancel) {}
        }
        .confirmationDialog("deleteHouseholdConfirm", isPresented: Binding(get: { householdDelete != nil },
            set: { if !$0 { householdDelete = nil } }), titleVisibility: .visible) {
            Button("delete", role: .destructive) {
                if let profile = householdDelete {
                    do { try store.deleteHousehold(profile) } catch { failed = true }
                }
                householdDelete = nil
            }
            Button("cancel", role: .cancel) { householdDelete = nil }
        }
    }

    private func fatalAlerts<V: View>(_ view: V) -> some View {
        view
        .alert(NestText.value("agenda_notifications_disabled", locale: locale, table: "NestAgenda"),
               isPresented: $remindersFailed) { Button("cancel", role: .cancel) {} }
        .alert("save_failed", isPresented: $failed) { Button("cancel", role: .cancel) {} }
        .confirmationDialog("eraseAllConfirm", isPresented: $eraseOpen, titleVisibility: .visible) {
            Button("eraseAll", role: .destructive) {
                do { try store.eraseAllData(); dismiss() } catch { failed = true }
            }
            Button("cancel", role: .cancel) {}
        }
    }

    private var help: some View {
        NavigationLink(NestGuideText.title(locale)) { NestQuickGuide() }
    }

    private var profiles: some View {
        Section("households") {
            ForEach(store.households) { profile in
                HStack {
                    Button {
                        do { try store.selectHousehold(profile.id) } catch { failed = true }
                    } label: {
                        if profile.name.isEmpty { Text("my_home") } else { Text(profile.name) }
                        if profile.id == store.activeHouseholdID { Image(systemName: "checkmark") }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    if commerce.hasVerifiedPremium && store.households.count > 1 {
                        Button(role: .destructive) { householdDelete = profile } label: {
                            Label("delete", systemImage: "trash").labelStyle(.iconOnly)
                        }.buttonStyle(.borderless)
                    }
                }
            }
            if commerce.isPremium {
                Button("addHousehold") { householdName = ""; householdEditor = true }
            }
        }
    }

    private var themeOptions: [NestAppearance] {
        NestAppearance.allCases.filter { !$0.premiumOnly || commerce.isPremium }
    }

    private var themeSelection: Binding<String> {
        Binding(get: { NestAppearance.effective(store.settings.theme, premium: commerce.isPremium).rawValue }, set: { chosen in
            guard themeOptions.contains(where: { $0.rawValue == chosen }) else { return }
            save { $0.theme = chosen }
        })
    }

    private func setting(_ key: WritableKeyPath<NestSettings, String>) -> Binding<String> {
        Binding(get: { store.settings[keyPath: key] }, set: { value in save { $0[keyPath: key] = value } })
    }

    private func setting(_ key: WritableKeyPath<NestSettings, String?>, fallback: String) -> Binding<String> {
        Binding(get: { store.settings[keyPath: key] ?? fallback }, set: { value in save { $0[keyPath: key] = value } })
    }

    private func save(_ change: (inout NestSettings) -> Void) {
        do { try store.updateSettings(change) } catch { failed = true }
    }

    private func orderButton(_ module: NestModule, amount: Int, icon: String, label: LocalizedStringKey) -> some View {
        let list = store.settings.dashboard
        let index = list.firstIndex(of: module) ?? 0
        let next = index + amount
        return Button {
            guard list.indices.contains(next), list[next] != .calendar else { return }
            save { $0.dashboard.swapAt(index, next) }
        } label: { Image(systemName: icon).padding(6) }
            .buttonStyle(.borderless)
            .accessibilityLabel(label)
            .disabled(!list.indices.contains(next) || list[next] == .calendar)
    }
}
