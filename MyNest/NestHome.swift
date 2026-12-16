import SwiftUI

struct NestHome: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var ads = NestAds()
    @State private var path = NavigationPath()
    @State private var showSettings = false
    @State private var search = ""
    @State private var bannerWidth: CGFloat = 0

    private var adContext: NestAdContext {
        NestAdContext(verifiedFree: commerce.adsEligible, network: commerce.internetAvailable,
                      cleanHome: path.isEmpty && !showSettings && search.isEmpty, foreground: scenePhase == .active)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        Image("NestBrand").resizable().scaledToFit().frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(verbatim: "MyNest").font(.largeTitle.weight(.bold))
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
                    if ads.ready && adContext.mayPresent {
                        NestAdsBanner(ads: ads, availableWidth: bannerWidth)
                    }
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
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home-module-\(module.rawValue)")
                        }
                    }
                }.frame(maxWidth: 1000).padding(20).frame(maxWidth: .infinity)
            }
            .navigationTitle("my_home")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Label("settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("homeSettings")
                }
            }
            .searchable(text: $search, prompt: Text("search"))
            .navigationDestination(for: NestModule.self, destination: destination)
            .navigationDestination(for: NestCalendarRoute.self) { calendar in
                NestCalendarView(initialDate: calendar.date)
            }
            .background {
                GeometryReader { geo in
                    Color.clear.onAppear { bannerWidth = max(0, geo.size.width - 40) }
                        .onChange(of: geo.size.width) { _, value in bannerWidth = max(0, value - 40) }
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack { NestSettingsView() }
                    .safeAreaInset(edge: .bottom) {
                        if ads.privacyRequired && commerce.internetAvailable {
                            Button(NestText.value("ad_privacy", locale: locale)) { Task { await ads.openPrivacyOptions() } }
                                .disabled(ads.showingPrivacy)
                                .padding(.horizontal).padding(.bottom, 8)
                        }
                    }
                    .alert(NestText.value("save_failed", locale: locale),
                           isPresented: Binding(get: { ads.privacyFormFailed }, set: { if !$0 { ads.clearPrivacyError() } })) {
                        Button("OK", role: .cancel) { ads.clearPrivacyError() }
                    }
            }
        }
        .background(NestAdsAnchor(ads: ads))
        .task(id: adContext) {
            // Disabling is immediate; delay enabling UI until navigation geometry is attached.
            let expected = adContext
            if expected.mayPresent { try? await Task.sleep(for: .milliseconds(260)) }
            guard !Task.isCancelled, adContext == expected else { return }
            await ads.update(expected)
        }
        .onChange(of: path.count) { before, after in
            guard before > 0, after == 0 else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                guard adContext.mayPresent else { return }
                await ads.update(adContext)
                guard adContext.mayPresent else { return }
                ads.returnedFromModule()
            }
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
    @State private var name = ""
    @State private var failed = false
    @State private var eraseOpen = false
    @State private var householdEditor = false
    @State private var householdName = ""
    @State private var householdDelete: NestHousehold?
    @State private var remindersFailed = false

    var body: some View {
        Form {
            Section("settings") {
                TextField("name", text: $name)
                    .textContentType(.givenName)
                    .onChange(of: name) { _, value in save { $0.userName = value } }
                Picker("language", selection: setting(\.language, fallback: NestText.suggested)) {
                    ForEach(NestText.languages, id: \.self) { Text(NestText.label($0)).tag($0) }
                }
                Picker("theme", selection: setting(\.theme)) {
                    ForEach(["system", "light", "dark"], id: \.self) {
                        Text(NestText.value($0, locale: locale)).tag($0)
                    }
                }
                Picker("currency", selection: setting(\.currency)) {
                    ForEach(NSLocale.isoCurrencyCodes, id: \.self) { Text($0).tag($0) }
                }
                Picker("country", selection: setting(\.country)) {
                    ForEach(Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }.sorted(), id: \.self) {
                        Text(locale.localizedString(forRegionCode: $0) ?? $0).tag($0)
                    }
                }
                Picker("units", selection: setting(\.units)) {
                    ForEach(["metric", "imperial"], id: \.self) { Text(NestText.value($0, locale: locale)).tag($0) }
                }
            }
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
            profiles
            NestSecuritySettingsView()
            NestBackupSettingsView(export: store.backupData, prepareRestore: store.prepareBackupRestore,
                                   canExport: commerce.isPremium, canRestore: commerce.canWork)
            Section {
                Button("reminderPermission") {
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
            Section("local_only") {
                Button("eraseAll", role: .destructive) { eraseOpen = true }
            }
        }
        .navigationTitle("settings")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { dismiss() } } }
        .onAppear { name = store.settings.userName }
        .alert("name", isPresented: $householdEditor) {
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
        .alert("save_failed", isPresented: $remindersFailed) { Button("cancel", role: .cancel) {} }
        .alert("save_failed", isPresented: $failed) { Button("cancel", role: .cancel) {} }
        .confirmationDialog("eraseAllConfirm", isPresented: $eraseOpen, titleVisibility: .visible) {
            Button("eraseAll", role: .destructive) {
                do { try store.eraseAllData(); dismiss() } catch { failed = true }
            }
            Button("cancel", role: .cancel) {}
        }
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
