import Charts
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct FinanceModuleView: View {
    let module: NestModule
    @EnvironmentObject private var store: NestStore
    @EnvironmentObject private var commerce: NestCommerce
    @Environment(\.locale) private var locale
    @State private var draft: NestRecord?
    @State private var selectedMeter: NestRecord?
    @State private var stockReceipt: NestRecord?
    @State private var showShoppingInsights = false
    @State private var queuedSuggestion: NestRecord?
    @State private var deleting: NestRecord?
    @State private var completing: NestRecord?
    @State private var error: String?
    @State private var search = ""
    @State private var category = ""
    @State private var currency = ""
    @State private var month = ""
    @State private var showExcluded = false
    @State private var budgetProposal = false
    @State private var export = false
    @State private var exportFormat = FinanceExport.Format.csv
    @State private var exportData: FinanceReportFile?

    enum Field {
        static let kind = "finance.kind"
        static let category = "finance.category"
        static let date = "finance.date"
        static let hidden = "finance.hidden"
        static let favorite = "finance.favorite"
        static let done = "finance.done"
        static let group = "finance.group"
        static let quantity = "finance.quantity"
        static let unit = "finance.unit"
        static let meter = "finance.meter"
        static let reading = "finance.reading"
        static let months = "finance.months"
        static let anchor = "finance.anchor"
        static let remind = "finance.remind_days"
        static let bill = "finance.bill"
        static let paidDue = "finance.paid_due"
        static let stockID = "finance.stock_id"
        static let inactive = "finance.inactive"
    }

    private func tr(_ key: String) -> String { NestText.value("finance." + key, locale: locale, table: "Finance") }
    private var rows: [NestRecord] { store.records(in: module) }
    private var expenseLedger: [NestRecord] {
        FinanceLedger.effective(store.records(in: .expenses).filter { $0.fields[Field.kind] != "budget" }, sources: store.records)
    }
    private var ledgers: [NestRecord] {
        module == .expenses ? expenseLedger : rows.filter { $0.fields[Field.kind] != "budget" }
    }
    private var filterGroups: [String] {
        let field = module == .shopping ? Field.group : Field.category
        return Array(Set(ledgers.compactMap { $0.fields[field] }.filter { !$0.isEmpty })).sorted()
    }
    private var currencies: [String] { Array(Set(ledgers.compactMap(\.currency))).sorted() }
    private var months: [String] {
        Array(Set(ledgers.map { String(day($0).prefix(7)) })).sorted(by: >)
    }
    private func day(_ row: NestRecord) -> String { row.fields[Field.date] ?? row.fields["paidOn"] ?? FinanceRules.day(row.createdAt) }
    private var visible: [NestRecord] {
        ledgers.filter { row in
            row.fields[Field.kind] != "reading" &&
            (search.isEmpty || [row.title, row.notes, row.fields[Field.category] ?? ""].contains { $0.localizedCaseInsensitiveContains(search) }) &&
            (category.isEmpty || row.fields[module == .shopping ? Field.group : Field.category] == category) &&
            (currency.isEmpty || row.currency == currency) &&
            (month.isEmpty || day(row).hasPrefix(month + "-")) &&
            (showExcluded || row.fields[Field.hidden] != "true")
        }.sorted {
            if module == .shopping {
                let left = $0.fields[Field.done] == "true", right = $1.fields[Field.done] == "true"
                if left != right { return !left }
            }
            return (day($0), $0.title, $0.id.uuidString) > (day($1), $1.title, $1.id.uuidString)
        }
    }
    private var totals: [FinancePoint] {
        visible.filter { $0.fields[Field.hidden] != "true" }.reduce(into: [String: Decimal]()) { result, row in
            if let amount = row.amount, let code = row.currency { result[code, default: 0] += amount }
        }.sorted { $0.key < $1.key }.map { FinancePoint(key: $0.key, value: $0.value) }
    }

    var body: some View {
        List {
            filterSection
            if module == .expenses || module == .income { overview }
            if module == .shopping {
                if commerce.isPremium {
                    Button(tr("shoppingInsights"), systemImage: "chart.bar") { showShoppingInsights = true }
                }
                let favorites = rows.filter { $0.fields[Field.favorite] == "true" }
                if !favorites.isEmpty {
                    Section(tr("favorites")) {
                        ForEach(favorites) { row in
                            Button {
                                var copy = NestRecord(module: .shopping, title: row.title)
                                copy.fields = row.fields.filter { [Field.group, Field.quantity, Field.unit, Field.category].contains($0.key) }
                                draft = copy
                            } label: { Label(row.title, systemImage: "plus.circle") }
                        }
                    }
                }
            }
            if visible.isEmpty { Text(tr("empty")).foregroundStyle(.secondary) }
            ForEach(visible) { row in recordRow(row) }
            if module == .expenses {
                if commerce.isPremium { forecastSection }
                budgets
            }
        }
        .searchable(text: $search, prompt: Text(tr("search")))
        .toolbar {
            if module == .utilities {
                Menu {
                    Button(tr("bill"), systemImage: "calendar.badge.clock") { add(kind: "bill") }
                    Button(tr("meter"), systemImage: "gauge.with.dots.needle.67percent") { add(kind: "meter") }
                } label: { Label(tr("add"), systemImage: "plus") }
            } else {
                Button { add(kind: "") } label: { Label(tr("add"), systemImage: "plus") }.accessibilityIdentifier("finance-add")
            }
        }
        .sheet(item: $draft) { row in
            FinanceEntryForm(record: row, afterSave: { draft = nil })
        }
        .sheet(isPresented: $showShoppingInsights, onDismiss: {
            if let idea = queuedSuggestion { draft = idea; queuedSuggestion = nil }
        }) {
            FinanceShoppingInsights { idea in queuedSuggestion = idea; showShoppingInsights = false }
        }
        .sheet(item: $stockReceipt) { purchase in
            FinanceReceiptStockView(purchase: purchase)
        }
        .sheet(item: $selectedMeter) { meter in
            FinanceMeterView(meter: meter)
        }
        .alert(tr("delete"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(tr("delete"), role: .destructive) {
                guard let row = deleting else { return }
                let children = rows.filter { $0.fields[Field.meter] == row.id.uuidString }
                tryAction { try store.transact(upserting: [], deleting: children + [row]) }
                deleting = nil
            }
            Button(tr("cancel"), role: .cancel) { deleting = nil }
        } message: { Text(deleting?.title ?? "") }
        .alert(tr("confirmPayment"), isPresented: Binding(get: { completing != nil }, set: { if !$0 { completing = nil } })) {
            Button(tr("confirmPayment")) {
                if let row = completing { tryAction { try pay(row) } }
                completing = nil
            }
            Button(tr("cancel"), role: .cancel) { completing = nil }
        } message: { Text(completing?.title ?? "") }
        .confirmationDialog(tr("createBudgets"), isPresented: $budgetProposal, titleVisibility: .visible) {
            Button(tr("createBudgets")) { tryAction { try createSuggestedBudgets() } }
        } message: { Text(tr("budgetHint")) }
        .alert(tr("error"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("ok"), role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
        .fileExporter(isPresented: $export, document: exportData, contentType: exportFormat.type, defaultFilename: "MyNest") { result in
            exportData = nil
            if case .failure = result { error = tr("failure") }
        }
    }

    @ViewBuilder private var filterSection: some View {
        if !filterGroups.isEmpty || module == .expenses || module == .income {
            Section(tr("filters")) {
                if !filterGroups.isEmpty {
                    Picker(tr(module == .shopping ? "group" : "category"), selection: $category) {
                        Text(tr("all")).tag("")
                        ForEach(filterGroups, id: \.self) { Text($0).tag($0) }
                    }
                }
                if module == .expenses || module == .income {
                    Picker(tr("currency"), selection: $currency) {
                        Text(tr("all")).tag("")
                        ForEach(currencies, id: \.self) { Text($0).tag($0) }
                    }
                    Picker(tr("period"), selection: $month) {
                        Text(tr("all")).tag("")
                        ForEach(months, id: \.self) { Text($0).tag($0) }
                    }
                    if module == .expenses { Toggle(tr("includeExcluded"), isOn: $showExcluded) }
                }
            }
        }
    }

    @ViewBuilder private var overview: some View {
        if !totals.isEmpty {
            Section(tr("summary")) {
                ForEach(totals) { total in
                    VStack(alignment: .leading) {
                        Text(money(total.value, code: total.key)).font(.title3.bold())
                        let byMonth = monthly(currency: total.key)
                        if !byMonth.isEmpty {
                            Chart(byMonth) { point in
                                BarMark(x: .value(tr("period"), point.key),
                                        y: .value(tr("amount"), NSDecimalNumber(decimal: point.value).doubleValue))
                            }.frame(minHeight: 116)
                            .accessibilityLabel(tr("summary"))
                        }
                        if module == .income {
                            let spent = expenseLedger.filter {
                                $0.currency == total.key && $0.fields[Field.hidden] != "true" && $0.fields[Field.kind] != "budget" &&
                                (month.isEmpty || day($0).hasPrefix(month + "-"))
                            }.compactMap(\.amount).reduce(0, +)
                            Text(tr("balance") + ": " + money(total.value - spent, code: total.key))
                                .font(.subheadline)
                        }
                    }
                }
                if commerce.isPremium {
                    Menu {
                        ForEach(FinanceExport.Format.allCases, id: \.self) { format in
                            Button(format.rawValue.uppercased()) { prepareExport(format) }
                        }
                    } label: { Label(tr("export"), systemImage: "square.and.arrow.up") }
                }
            }
        }
    }

    private var forecastCurrency: String { currency.isEmpty ? store.settings.currency : currency }
    private var forecast: FinanceForecast.Projection {
        let scheduledCategories = Set([tr("utilities"), tr("subscriptions"), "utilities", "subscriptions"])
        let historical = ledgers.compactMap { row -> FinanceForecast.Historical? in
            guard row.fields[Field.hidden] != "true", let amount = row.amount, let currency = row.currency else { return nil }
            let category = row.fields[Field.category, default: ""]
            let source = row.fields["sourceModule"] ?? ""
            let scheduled = scheduledCategories.contains(category) || ["utilities", "subscriptions"].contains(source)
                || row.fields[Field.bill] != nil || row.fields["paymentKey"] != nil
            return .init(day: day(row), amount: amount, currency: currency, category: category, scheduleSource: scheduled)
        }
        let utilities = store.records(in: .utilities).compactMap { row -> FinanceForecast.FuturePayment? in
            guard row.fields[Field.kind] == "bill", row.fields[Field.inactive] != "true", let amount = row.amount, let code = row.currency else { return nil }
            return .init(day: day(row), months: Int(row.fields[Field.months, default: "0"]) ?? 0,
                         anchor: Int(row.fields[Field.anchor, default: "1"]) ?? 1, amount: amount,
                         currency: code, category: tr("utilities"))
        }
        let subscriptions = store.records(in: .subscriptions).compactMap { row -> FinanceForecast.FuturePayment? in
            guard row.fields["kind"] != "paymentReceipt", row.fields["active"] != "false", let due = row.fields["dueDate"],
                  let amount = row.amount, let code = row.currency else { return nil }
            return .init(day: due, months: Int(row.fields["months", default: "0"]) ?? 0,
                         anchor: Int(row.fields["anchor", default: "1"]) ?? 1, amount: amount,
                         currency: code, category: tr("subscriptions"))
        }
        return FinanceForecast.project(history: historical, payments: utilities + subscriptions, currency: forecastCurrency, today: Date())
    }

    @ViewBuilder private var forecastSection: some View {
        let result = forecast
        if !result.totals.isEmpty {
            Section(tr("forecast")) {
                Text(result.month + " · " + money(result.totals.values.reduce(Decimal.zero, +), code: forecastCurrency))
                    .font(.headline)
                Text(tr("forecastHint")).font(.footnote).foregroundStyle(.secondary)
                ForEach(result.totals.keys.sorted(), id: \.self) { category in
                    LabeledContent(category.isEmpty ? tr("uncategorized") : category,
                                   value: money(result.totals[category, default: Decimal.zero], code: forecastCurrency))
                }
                Button(tr("createBudgets"), systemImage: "plus.circle") { budgetProposal = true }
            }
        }
    }

    private func createSuggestedBudgets() throws {
        let result = forecast
        let existing = rows.filter { $0.fields[Field.kind] == "budget" && $0.currency == forecastCurrency &&
            day($0).hasPrefix(result.month + "-") }
        let used = Set(existing.map { $0.fields[Field.category, default: ""] })
        let additions: [NestRecord] = result.totals.compactMap { key, amount in
            guard !key.isEmpty, !used.contains(key), amount > 0 else { return nil }
            var budget = NestRecord(module: .expenses, title: key)
            budget.amount = amount; budget.currency = forecastCurrency
            budget.fields = [Field.kind: "budget", Field.category: key, Field.date: result.month + "-01"]
            return budget
        }
        if !additions.isEmpty { try store.transact(upserting: additions, deleting: []) }
    }

    @ViewBuilder private var budgets: some View {
        Section(tr("budget")) {
            ForEach(rows.filter { $0.fields[Field.kind] == "budget" }) { budget in budgetRow(budget) }
            Button(tr("addBudget"), systemImage: "plus.circle") { add(kind: "budget") }
        }
    }

    private func money(_ amount: Decimal, code: String) -> String {
        FinanceRules.display(amount, locale: locale, currency: code)
    }

    private func budgetRow(_ budget: NestRecord) -> some View {
        let range = String(day(budget).prefix(7))
        let group = budget.fields[Field.category, default: ""]
        let code = budget.currency ?? store.settings.currency
        var used: Decimal = 0
        for row in ledgers where row.currency == code && day(row).hasPrefix(range + "-") {
            if row.fields[Field.hidden] != "true" && (group.isEmpty || row.fields[Field.category] == group) {
                used += row.amount ?? 0
            }
        }
        let usedText = money(used, code: code)
        let limitText = money(budget.amount ?? 0, code: code)
        let details = "\(range) · \(usedText) / \(limitText)"
        return Button { draft = budget } label: {
            VStack(alignment: .leading) {
                Text(budget.title)
                Text(details).font(.footnote).foregroundStyle(.secondary)
            }
        }.swipeActions { Button(tr("delete"), role: .destructive) { deleting = budget } }
    }

    private func add(kind: String) {
        var row = NestRecord(module: module, title: "")
        if !kind.isEmpty { row.fields[Field.kind] = kind }
        draft = row
    }

    @ViewBuilder private func recordRow(_ row: NestRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if module == .shopping {
                    let isDone = row.fields[Field.done] == "true"
                    Button {
                        var changed = row
                        changed.fields[Field.done] = isDone ? "false" : "true"
                        changed.fields["finance.purchased_on"] = isDone ? nil : FinanceRules.day(Date())
                        tryAction { try store.upsert(changed) }
                    } label: { Image(systemName: isDone ? "checkmark.circle.fill" : "circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(tr(isDone ? "markOpen" : "markBought"))
                }
                Button {
                    if row.fields[Field.kind] == "meter" { selectedMeter = row } else { draft = row }
                } label: {
                    VStack(alignment: .leading) {
                        Text(row.title).font(.headline)
                        Text(subtitle(row)).font(.footnote).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
                .accessibilityLabel(Text(row.title))
                .accessibilityValue(Text(subtitle(row)))
                .accessibilityIdentifier("finance-entry-" + (row.fields["sourceID"] ?? row.id.uuidString))
                if module == .shopping && row.fields[Field.favorite] == "true" {
                    Image(systemName: "heart.fill").accessibilityLabel(tr("favorite"))
                }
            }
            if module == .shopping && row.fields["finance.receipt_review"] != nil {
                Button(tr("stockReceipt"), systemImage: "shippingbox") { stockReceipt = row }.buttonStyle(.borderless)
            }
            if row.fields[Field.kind] == "bill" && row.fields[Field.inactive] != "true" && day(row) <= FinanceRules.day(Date()) {
                Button(tr("confirmPayment"), systemImage: "checkmark.circle") { completing = row }
                    .buttonStyle(.borderless)
            }
        }
        .swipeActions {
            Button(tr("delete"), role: .destructive) { deleting = row }
            if row.fields[Field.kind] == "meter" { Button(tr("edit")) { draft = row }.tint(.blue) }
        }
    }

    private func subtitle(_ row: NestRecord) -> String {
        var components: [String] = []
        if module == .shopping {
            let quantity = [row.fields[Field.quantity], row.fields[Field.unit]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            if !quantity.isEmpty { components.append(quantity) }
            if let group = row.fields[Field.group], !group.isEmpty { components.append(group) }
        } else if row.fields[Field.kind] == "meter" {
            if let unit = row.fields[Field.unit], !unit.isEmpty { components.append(unit) }
        } else { components.append(day(row)) }
        if let amount = row.amount, let code = row.currency { components.append(money(amount, code: code)) }
        return components.joined(separator: " · ")
    }

    private func monthly(currency code: String) -> [FinancePoint] {
        let matching = visible.filter { $0.currency == code && $0.fields[Field.hidden] != "true" }
        return matching.reduce(into: [String: Decimal]()) {
            $0[String(day($1).prefix(7)), default: 0] += $1.amount ?? 0
        }.sorted { $0.key < $1.key }.suffix(6).map { FinancePoint(key: $0.key, value: $0.value) }
    }

    private func pay(_ displayed: NestRecord) throws {
        guard var bill = rows.first(where: { $0.id == displayed.id }), bill.fields[Field.kind] == "bill",
              bill.fields[Field.inactive] != "true", day(bill) == day(displayed), let amount = bill.amount,
              let code = bill.currency else { throw FinanceInputError.invalid }
        let due = day(bill)
        let payments = store.records(in: .expenses)
        guard !payments.contains(where: { $0.fields[Field.bill] == bill.id.uuidString && $0.fields[Field.paidDue] == due })
        else { throw FinanceInputError.invalid }
        var paid = NestRecord(module: .expenses, title: bill.title)
        paid.amount = amount
        paid.currency = code
        paid.notes = bill.notes
        paid.fields = [Field.bill: bill.id.uuidString, Field.paidDue: due, Field.date: FinanceRules.day(Date()),
                       Field.category: bill.fields[Field.category] ?? tr("utilities")]
        let interval = Int(bill.fields[Field.months, default: "0"]) ?? 0
        let anchor = Int(bill.fields[Field.anchor, default: "0"]) ?? 0
        if let next = FinanceRules.nextDue(after: due, months: interval, anchor: anchor) {
            bill.fields[Field.date] = next
        } else { bill.fields[Field.inactive] = "true" }
        try store.transact(upserting: [bill, paid], deleting: [])
    }

    private func tryAction(_ run: () throws -> Void) {
        do { try run() } catch { self.error = tr("failure") }
    }

    private func prepareExport(_ format: FinanceExport.Format) {
        do {
            let bytes: Data
            switch format {
            case .csv: bytes = FinanceExport.csv(exportRows)
            case .pdf: bytes = try FinanceExport.pdf(title: "MyNest · " + tr("summary"), rows: exportRows)
            case .xlsx: bytes = try FinanceExport.workbook(exportRows)
            }
            exportFormat = format
            exportData = FinanceReportFile(data: bytes)
            export = true
        } catch { self.error = tr("failure") }
    }

    private var exportRows: [[String]] {
        let header = [tr("title"), tr("date"), tr("amount"), tr("currency"), tr("category"), tr("notes")]
        let data = visible.filter { $0.fields[Field.hidden] != "true" }.map { row in
            [row.title, day(row), row.amount.map(FinanceRules.wire) ?? "", row.currency ?? "",
             row.fields[Field.category] ?? "", row.notes]
        }
        return [header] + data
    }
}

private struct FinancePoint: Identifiable {
    let key: String
    let value: Decimal
    var id: String { key }
}

private enum FinanceInputError: Error { case invalid }

private struct FinanceReportFile: FileDocument {
    static var readableContentTypes: [UTType] { FinanceExport.Format.allCases.map(\.type) }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
