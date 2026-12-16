import Charts
import LocalAuthentication
import StoreKit
import SwiftUI

enum NestSubscriptionCatalog {
    static let names = [
        "Spotify", "Netflix", "Apple TV", "Disney+", "YouTube Premium", "Prime Video", "HBO Max", "Apple Music",
        "Amazon Prime", "Apple One", "YouTube Music", "Deezer", "TIDAL", "Amazon Music Unlimited", "SoundCloud Go+",
        "Audible", "Storytel", "BookBeat", "Nextory", "Kindle Unlimited", "Crunchyroll", "Paramount+", "SkyShowtime",
        "Viaplay", "MUBI", "iCloud+", "Google One", "Microsoft 365", "Dropbox", "Adobe Creative Cloud", "ChatGPT Plus",
        "ChatGPT Pro", "Google AI Pro", "Canva Pro", "Notion", "Duolingo Super", "Babbel", "LinkedIn Premium", "Strava",
        "Fitbit Premium", "Xbox Game Pass", "PlayStation Plus", "Nintendo Switch Online", "EA Play", "GeForce NOW",
        "Apple Arcade", "Discord Nitro", "Twitch Turbo", "NordVPN", "Surfshark", "Proton VPN", "ExpressVPN",
        "1Password", "Bitwarden Premium", "Ruutu+", "MTV Katsomo+", "Elisa Viihde"
    ]
    static func suggestions(_ query: String) -> [String] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return names.filter { name in
            let candidate = name == "Apple TV" ? "Apple TV Apple TV+" : name
            return terms.allSatisfy { candidate.localizedCaseInsensitiveContains(String($0)) }
        }
    }
}

enum NestPaymentRules {
    static func nextDue(_ due: String, months: Int, anchor: Int) -> String? {
        guard (1...120).contains(months), (1...31).contains(anchor),
              let date = NestCivilTime.day(due) else { return nil }
        let cal = NestCivilTime.calendar()
        guard let start = cal.dateInterval(of: .month, for: date)?.start,
              let next = cal.date(byAdding: .month, value: months, to: start),
              let count = cal.range(of: .day, in: .month, for: next)?.count,
              let result = cal.date(byAdding: .day, value: min(anchor, count) - 1, to: next) else { return nil }
        return NestCivilTime.key(result)
    }

    static func amount(_ input: String, currency: String, locale: Locale) -> Decimal? {
        guard Locale.Currency.isoCurrencies.contains(where: { $0.identifier == currency }) else { return nil }
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".").replacingOccurrences(of: ",", with: ".")
        guard input.range(of: #"^[0-9]{1,14}(\.[0-9]{1,3})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: input, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let nf = NumberFormatter()
        nf.numberStyle = .currency
        nf.currencyCode = currency
        var rounded = amount
        var original = amount
        NSDecimalRound(&rounded, &original, nf.maximumFractionDigits, .plain)
        return rounded == original ? amount : nil
    }
}

struct NestSubscriptionsView: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @State private var draft: Editor?
    @State private var purchase = false
    @State private var manage = false
    @State private var delete: NestRecord?
    @State private var saveFailed = false
    @State private var chartCurrency = ""

    private enum Editor: Identifiable {
        case new, edit(NestRecord), paid(NestRecord)
        var id: String {
            switch self {
            case .new: "new"
            case .edit(let row): "edit:" + row.id.uuidString
            case .paid(let row): "paid:" + row.id.uuidString
            }
        }
    }

    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestAgenda") }
    private var all: [NestRecord] { store.records.filter { $0.module == .subscriptions } }
    private var subscriptions: [NestRecord] { all.filter { $0.fields["kind"] != "paymentReceipt" } }
    private var history: [NestRecord] { all.filter { $0.fields["kind"] == "paymentReceipt" }.sorted { ($0.fields["paidOn"] ?? "") > ($1.fields["paidOn"] ?? "") } }
    private var currencies: [String] { Array(Set(history.compactMap(\.currency))).sorted() }

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: commerce.isPremium ? "crown.fill" : "crown").accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text("MyNest").font(.headline)
                        Text(commerce.pendingPurchase ? t("commerce_pending") : (commerce.isPremium ? "Premium" : "Free"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Button(t(commerce.canManage || commerce.isPremium ? "manage_subscription" : "subscribe_premium")) {
                    if commerce.canManage { manage = true } else { purchase = true }
                }
                .accessibilityIdentifier("subscriptions.mynest.plan")
            }
            if commerce.canWork {
            Section {
                Button { draft = .new } label: { Label(t("h_subscriptions"), systemImage: "plus") }
                ForEach(subscriptions) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        Button { draft = .edit(row) } label: {
                            HStack {
                                NestServiceBadge(name: row.title)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.title).font(.headline)
                                    if let amount = row.amount, let currency = row.currency {
                                        Text(amount, format: .currency(code: currency).locale(locale)).foregroundStyle(.secondary)
                                    }
                                    if row.fields["active"] == "false" { Text(t("h_paid")).foregroundStyle(.secondary) }
                                    else if let due = row.fields["dueDate"].flatMap({ NestCivilTime.day($0) }) {
                                        Text(due, format: .dateTime.day().month().year().locale(locale)).foregroundStyle(.secondary)
                                    }
                                    if !row.notes.isEmpty { Text(row.notes).font(.caption).foregroundStyle(.secondary) }
                                }
                            }.foregroundStyle(.primary)
                        }.buttonStyle(.borderless)
                        if row.fields["active"] != "false" {
                            Button(t("h_pay")) { draft = .paid(row) }.buttonStyle(.bordered)
                        }
                    }
                    .swipeActions { Button(role: .destructive) { delete = row } label: { Label(t("delete"), systemImage: "trash") } }
                }
            }
            Section(t("h_paid")) {
                if history.isEmpty { Text(t("agenda_none")).foregroundStyle(.secondary) }
                ForEach(history) { row in
                    LabeledContent {
                        if let amount = row.amount, let currency = row.currency { Text(amount, format: .currency(code: currency).locale(locale)) }
                    } label: {
                        Text(row.title)
                        if let date = row.fields["paidOn"].flatMap({ NestCivilTime.day($0) }) {
                            Text(date, format: .dateTime.day().month().year().locale(locale)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !currencies.isEmpty {
                Section(t("commerce_recurring_expenses")) {
                    Picker(t("currency"), selection: $chartCurrency) {
                        ForEach(currencies, id: \.self) { Text($0).tag($0) }
                    }
                    NestSubscriptionChart(points: totals, dateLabel: t("event_date"), priceLabel: t("price"))
                }
            }
            } else {
                Section { Label(NestText.value("free_needs_internet", locale: locale), systemImage: "wifi.slash") }
            }
        }
        .onAppear { selectCurrency() }
        .onChange(of: currencies) { _ in selectCurrency() }
        .navigationTitle(t("h_subscriptions"))
        .onChange(of: commerce.canWork) { _, allowed in
            if !allowed { draft = nil; delete = nil }
        }
        .sheet(item: $draft) { item in
            switch item {
            case .new: NestSubscriptionEditor()
            case .edit(let row): NestSubscriptionEditor(record: row)
            case .paid(let row): NestSubscriptionEditor(record: row, payment: true)
            }
        }
        .sheet(isPresented: $purchase) { NestCommercePlans() }
        .manageSubscriptionsSheet(isPresented: $manage)
        .confirmationDialog(t("confirm_delete"), isPresented: Binding(get: { delete != nil }, set: { if !$0 { delete = nil } }),
                            titleVisibility: .visible, presenting: delete) { record in
            Button(t("delete"), role: .destructive) {
                guard commerce.canWork else { return }
                do { try store.delete(record); delete = nil } catch { saveFailed = true }
            }.disabled(!commerce.canWork)
            Button(t("cancel"), role: .cancel) { delete = nil }
        }
        .alert(t("agenda_save_failed"), isPresented: $saveFailed) { Button("OK", role: .cancel) {} }
    }

    private func selectCurrency() {
        if !currencies.contains(chartCurrency) { chartCurrency = currencies.first ?? "" }
    }
    private var totals: [NestSubscriptionChart.Point] {
        var values: [String: Decimal] = [:]
        for row in history where row.currency == chartCurrency {
            if let date = row.fields["paidOn"], let amount = row.amount { values[String(date.prefix(7)), default: 0] += amount }
        }
        return values.sorted { $0.key < $1.key }.suffix(12).map { NestSubscriptionChart.Point(id: $0.key, total: NSDecimalNumber(decimal: $0.value).doubleValue) }
    }
}

private struct NestSubscriptionChart: View {
    struct Point: Identifiable {
        let id: String
        let total: Double
    }
    let points: [Point]
    let dateLabel: String
    let priceLabel: String

    var body: some View {
        Chart(points) { point in
            BarMark(x: .value(dateLabel, point.id), y: .value(priceLabel, point.total))
        }
        .frame(height: 160)
    }
}

private struct NestServiceBadge: View {
    let name: String
    private var glyph: String { name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased() }
    private var tint: Color {
        let palette: [Color] = [.blue, .purple, .teal, .indigo, .brown, .green]
        let index = name.lowercased().utf8.reduce(0) { ($0 + Int($1)) % palette.count }
        return palette[index]
    }
    @ViewBuilder var body: some View {
        #if DEBUG
        if let mark = NestDebugSubscriptionMarks.image(for: name) {
            Image(uiImage: mark)
                .renderingMode(.original).resizable().scaledToFit()
                .frame(width: 29, height: 29)
                .frame(width: 42, height: 42)
                .background(Color(red: 0.0902, green: 0.1294, blue: 0.1686), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
        } else {
            initials
        }
        #else
        initials
        #endif
    }

    private var initials: some View {
        Text(glyph.isEmpty ? "+" : glyph).bold()
            .font(.callout).foregroundStyle(.white).frame(width: 42, height: 42)
            .background(tint.opacity(0.9), in: RoundedRectangle(cornerRadius: 11)).accessibilityHidden(true)
    }
}

private struct NestSubscriptionEditor: View {
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let record: NestRecord?
    let payment: Bool
    @State private var title: String
    @State private var amountText: String
    @State private var currency: String
    @State private var due: Date
    @State private var months: Int
    @State private var days: Int
    @State private var notes: String
    @State private var active: Bool
    @State private var include: Bool
    @State private var paid = Date()
    @State private var catalog = false
    @State private var query = ""
    @State private var saveFailed = false

    init(record: NestRecord? = nil, payment: Bool = false) {
        self.record = record
        self.payment = payment
        _title = State(initialValue: record?.title ?? "")
        _amountText = State(initialValue: record?.amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
        _currency = State(initialValue: record?.currency ?? "")
        _due = State(initialValue: record?.fields["dueDate"].flatMap { NestCivilTime.day($0) } ?? Date())
        _months = State(initialValue: record?.fields["months"].flatMap(Int.init) ?? 1)
        _days = State(initialValue: record?.fields["reminderDays"].flatMap(Int.init) ?? 3)
        _notes = State(initialValue: record?.notes ?? "")
        _active = State(initialValue: record?.fields["active"] != "false")
        _include = State(initialValue: payment)
    }
    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestAgenda") }
    private var code: String { currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
    private var amount: Decimal? { NestPaymentRules.amount(amountText, currency: code, locale: locale) }

    var body: some View {
        NavigationStack {
            Form {
                if payment { Text(title).font(.headline) }
                else {
                    TextField(t("agenda_title"), text: $title)
                    Button(t("commerce_catalog")) { catalog = true }
                    DatePicker(t("h_next_date"), selection: $due, displayedComponents: .date)
                    TextField(t("currency"), text: $currency).textInputAutocapitalization(.characters)
                    Stepper(t("h_month_interval") + ": " + months.formatted(.number.locale(locale)), value: $months, in: 0...120)
                    Text(t("h_once_hint")).font(.caption).foregroundStyle(.secondary)
                    Stepper(t("reminder_days") + ": " + days.formatted(.number.locale(locale)), value: $days, in: 0...3650)
                    TextField(t("agenda_notes"), text: $notes, axis: .vertical)
                    Toggle(t("h_active"), isOn: $active)
                }
                TextField(t("price"), text: $amountText).keyboardType(.decimalPad)
                if payment || (record == nil && active) {
                    Toggle(t("add_to_expenses"), isOn: $include)
                    if payment || include { DatePicker(t("event_date"), selection: $paid, in: ...Date(), displayedComponents: .date) }
                }
            }
            .disabled(!commerce.canWork)
            .navigationTitle(t(payment ? "h_pay" : "h_subscriptions"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("save"), action: save).disabled(!commerce.canWork || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || amount == nil)
                }
            }
            .sheet(isPresented: $catalog) {
                NavigationStack {
                    List(NestSubscriptionCatalog.suggestions(query), id: \.self) { name in
                        Button {
                            title = name
                            catalog = false
                        } label: { HStack { NestServiceBadge(name: name); Text(name) } }
                    }
                    .searchable(text: $query)
                    .navigationTitle(t("commerce_catalog"))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("cancel")) { catalog = false } } }
                }
            }
            .alert(t("agenda_save_failed"), isPresented: $saveFailed) { Button("OK", role: .cancel) {} }
            .onAppear { if currency.isEmpty { currency = store.settings.currency } }
        }
    }

    private func save() {
        guard commerce.canWork, let amount else { return }
        do {
            var row = record ?? NestRecord(module: .subscriptions, title: title)
            if !payment {
                row.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                row.notes = notes
                row.amount = amount
                row.currency = code
                let newDue = NestCivilTime.key(due)
                if row.fields["dueDate"] != newDue { row.fields["anchor"] = String(NestCivilTime.calendar().component(.day, from: due)) }
                row.fields["dueDate"] = newDue
                row.fields["months"] = String(months)
                row.fields["reminderDays"] = String(days)
                row.fields["active"] = active ? "true" : "false"
            }
            if payment || (record == nil && active && include) {
                if let original = record, store.records.first(where: { $0.id == original.id }) != original { throw NestDataError.invalidRecord }
                guard let due = row.fields["dueDate"], row.fields["active"] != "false",
                      !store.records.contains(where: { $0.fields["paymentKey"] == row.id.uuidString + "|" + due }) else { throw NestDataError.invalidRecord }
                var history = NestRecord(module: .subscriptions, title: row.title)
                history.notes = row.notes
                history.amount = amount
                history.currency = code
                let paidDay = NestCivilTime.key(paid)
                let key = row.id.uuidString + "|" + due
                history.fields = ["kind": "paymentReceipt", "paymentKey": key, "paidOn": paidDay, "subscriptionID": row.id.uuidString]
                var records = [history]
                if include {
                    var expense = NestRecord(module: .expenses, title: row.title)
                    expense.notes = row.notes
                    expense.amount = amount
                    expense.currency = code
                    expense.fields = ["paidOn": paidDay, "finance.date": paidDay, "finance.bill": row.id.uuidString,
                                      "finance.paid_due": due, "category": "subscriptions", "finance.category": "subscriptions"]
                    records.append(expense)
                }
                if let next = NestPaymentRules.nextDue(due, months: row.fields["months"].flatMap(Int.init) ?? 0,
                                                       anchor: row.fields["anchor"].flatMap(Int.init) ?? 1) {
                    row.fields["dueDate"] = next
                } else { row.fields["active"] = "false" }
                records.append(row)
                try store.transact(upserting: records, deleting: [])
            } else { try store.upsert(row) }
            dismiss()
        } catch { saveFailed = true }
    }
}

struct NestCommercePlans: View {
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var manage = false
    @State private var trials: [String: Product.SubscriptionOffer] = [:]
    #if DEBUG
    @State private var authenticationFailed = false
    #endif
    private func t(_ key: String) -> String { NestText.value(key, locale: locale, table: "NestAgenda") }

    var body: some View {
        NavigationStack {
            List {
                if commerce.pendingPurchase { Text(t("commerce_pending")) }
                if !commerce.configured { Text(t("commerce_unavailable")) }
                if commerce.canManage { Button(t("manage_subscription")) { manage = true } }
                ForEach(commerce.products, id: \.id) { product in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(product.displayName).font(.headline)
                        Text(product.description)
                        if let offer = trials[product.id] {
                            Text(t("trial_offer") + " · " + duration(offer.period, multiplier: offer.periodCount))
                        }
                        if let interval = product.subscription?.subscriptionPeriod {
                            Text(product.displayPrice + " · " + duration(interval))
                        } else { Text(product.displayPrice) }
                        Button(t("subscribe_premium")) { Task { await commerce.purchase(product) } }
                            .disabled(!commerce.internetAvailable || commerce.isPremium || commerce.pendingPurchase || commerce.busy)
                    }
                }
                if commerce.configured {
                    Text(t("commerce_terms")).font(.footnote).foregroundStyle(.secondary)
                    if let raw = Bundle.main.object(forInfoDictionaryKey: "MyNestPrivacyPolicyURL") as? String,
                       let url = URL(string: raw), url.scheme == "https" {
                        Link(t("commerce_privacy"), destination: url)
                    }
                    if let eula = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/") {
                        Link(t("commerce_eula"), destination: eula)
                    }
                    Button(t("commerce_restore")) { Task { await commerce.restore() } }
                        .disabled(!commerce.internetAvailable || commerce.busy)
                }
                if let issue = commerce.issue { Text(t(issue.rawValue)).foregroundStyle(.secondary) }
                #if DEBUG
                Picker(t("commerce_debug_title"), selection: Binding(get: { commerce.debugPlan }, set: selectDebug)) {
                    ForEach(NestCommerce.DebugPlan.allCases, id: \.self) { Text(t($0.titleKey)).tag($0) }
                }
                #endif
            }
            .navigationTitle("MyNest Premium")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("cancel")) { dismiss() } } }
            .manageSubscriptionsSheet(isPresented: $manage)
            .task { await commerce.refresh() }
            .task(id: commerce.products.map(\.id)) { await checkTrials() }
            #if DEBUG
            .alert(t("commerce_debug_lock"), isPresented: $authenticationFailed) { Button("OK", role: .cancel) {} }
            #endif
        }
    }

    private func checkTrials() async {
        var found: [String: Product.SubscriptionOffer] = [:]
        for product in commerce.products {
            if let info = product.subscription, let offer = info.introductoryOffer,
               offer.paymentMode == .freeTrial, await info.isEligibleForIntroOffer {
                found[product.id] = offer
            }
        }
        if !Task.isCancelled { trials = found }
    }

    #if DEBUG
    private func selectDebug(_ plan: NestCommerce.DebugPlan) {
        if plan == .store { commerce.debugPlan = .store; return }
        Task {
            let context = LAContext()
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
                authenticationFailed = true
                return
            }
            do {
                if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: t("commerce_debug_title")) {
                    commerce.debugPlan = plan
                }
            } catch { authenticationFailed = true }
        }
    }
    #endif

    private func duration(_ period: Product.SubscriptionPeriod, multiplier: Int = 1) -> String {
        var components = DateComponents()
        switch period.unit {
        case .day: components.day = period.value * multiplier
        case .week: components.weekOfMonth = period.value * multiplier
        case .month: components.month = period.value * multiplier
        case .year: components.year = period.value * multiplier
        @unknown default: return ""
        }
        var c = Calendar(identifier: .gregorian)
        c.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.calendar = c
        return formatter.string(from: components) ?? ""
    }
}
