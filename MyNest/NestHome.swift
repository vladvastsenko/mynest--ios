import SwiftUI

struct NestHome: View {
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @State private var showSettings = false
    @State private var search = ""

    var body: some View {
        NavigationStack {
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
                    #if MYNEST_FULL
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
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    #endif
                }.frame(maxWidth: 1000).padding(20).frame(maxWidth: .infinity)
            }
            .navigationTitle("my_home")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Label("settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("homeSettings")
                }
            }
            #if MYNEST_FULL
            .searchable(text: $search, prompt: Text("search"))
            .navigationDestination(for: NestModule.self, destination: destination)
            #endif
            .sheet(isPresented: $showSettings) { NavigationStack { NestSettingsView() } }
        }
    }

    #if MYNEST_FULL
    private var shownModules: [NestModule] {
        let ordered = store.settings.dashboard + NestModule.homeOrder.filter { !store.settings.dashboard.contains($0) }
        return ordered.filter {
            $0 != .calendar && !store.settings.hidden.contains($0)
                && (search.isEmpty || NestText.value($0.key, locale: locale).localizedCaseInsensitiveContains(search))
        }
    }

    @ViewBuilder private func destination(_ module: NestModule) -> some View {
        switch module {
        case .calendar: NestCalendarView()
        case .subscriptions: NestSubscriptionsView()
        case .documents: DocumentModuleView()
        case .shopping, .expenses, .income, .utilities: FinanceModuleView(module: module)
        case .belongings, .transport, .stock, .maintenance, .medicine, .pets: HouseholdModuleView(module: module)
        }
    }
    #endif
}

struct NestSettingsView: View {
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var failed = false
    @State private var eraseOpen = false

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
            #if MYNEST_FULL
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
            #endif
            Section("local_only") {
                Button("eraseAll", role: .destructive) { eraseOpen = true }
            }
        }
        .navigationTitle("settings")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { dismiss() } } }
        .onAppear { name = store.settings.userName }
        .alert("save_failed", isPresented: $failed) { Button("cancel", role: .cancel) {} }
        .confirmationDialog("eraseAllConfirm", isPresented: $eraseOpen, titleVisibility: .visible) {
            Button("eraseAll", role: .destructive) {
                do { try store.eraseAllData(); dismiss() } catch { failed = true }
            }
            Button("cancel", role: .cancel) {}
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
