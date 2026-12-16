import Charts
import SwiftUI

enum FinanceShoppingRules {
    struct Price: Identifiable {
        let title: String
        let merchant: String
        let date: String
        let currency: String
        let amount: Decimal
        var id: String { [title, merchant, date, currency, FinanceRules.wire(amount)].joined(separator: "\u{001f}") }
    }
    struct BasketEstimate {
        let amount: Decimal
        let matched: Int
        let active: Int
    }

    static func key(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    static func medianInterval(_ days: [String], now: Date, calendar: Calendar = .autoupdatingCurrent) -> Int? {
        let today = calendar.startOfDay(for: now)
        guard let lower = calendar.date(byAdding: .day, value: -365, to: today) else { return nil }
        let sorted = Set(days.compactMap { FinanceRules.date($0, calendar: calendar) }.map { calendar.startOfDay(for: $0) })
            .filter { $0 >= lower && $0 <= today }.sorted()
        let gaps = zip(sorted, sorted.dropFirst()).compactMap { calendar.dateComponents([.day], from: $0.0, to: $0.1).day }.sorted()
        return gaps.count >= 2 ? gaps[gaps.count / 2] : nil
    }

    static func basket(items: [(title: String, quantity: String, unit: String)], prices: [Price], currency: String) -> BasketEstimate {
        let latest = Dictionary(grouping: prices.filter { $0.currency == currency }, by: { key($0.title) })
        var amount: Decimal = 0
        var matched = 0
        for item in items where item.unit.isEmpty {
            guard item.quantity.range(of: #"^[0-9]{1,14}(?:\.0+)?$"#, options: .regularExpression) != nil,
                  let qty = Decimal(string: item.quantity, locale: Locale(identifier: "en_US_POSIX")), qty > 0,
                  let price = latest[key(item.title)]?.max(by: { $0.date < $1.date }) else { continue }
            amount += qty * price.amount
            matched += 1
        }
        return BasketEstimate(amount: amount, matched: matched, active: items.count)
    }

    static func categoryTotals(_ receipts: [NestReceiptScan], currency: String, groups: [String: String]) -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for receipt in receipts where receipt.currency == currency {
            guard let total = NestReceiptScan.amount(receipt.total) else { continue }
            var sum: Decimal = 0
            for line in receipt.lines {
                guard let amount = NestReceiptScan.amount(line.amount) else { continue }
                sum += amount
                totals[groups[key(line.name)] ?? "", default: 0] += amount
            }
            totals["", default: 0] += total - sum
        }
        return totals.filter { $0.value != 0 }
    }
}

@MainActor
struct FinanceShoppingInsights: View {
    private typealias Field = FinanceModuleView.Field
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var currency = ""
    @State private var query = ""
    @State private var period = ""
    let onSuggestion: (NestRecord) -> Void

    private struct Suggestion: Identifiable {
        let id: String
        let title: String
        var quantity = ""
        var unit = ""
        var productID = ""
        var low = false
        var due = false
    }

    private func tr(_ key: String) -> String { NestText.value("finance." + key, locale: locale, table: "Finance") }
    private var shopping: [NestRecord] { store.records(in: .shopping) }
    private var active: [NestRecord] { shopping.filter { $0.fields[Field.done] != "true" } }
    private var stock: [NestRecord] { store.records(in: .stock) }
    private var products: [NestRecord] { stock.filter { $0.householdKind == "record" } }
    private var receipts: [NestReceiptScan] {
        var seen = Set<String>()
        return (shopping + store.records(in: .documents)).compactMap { row in
            guard let data = row.fields["finance.receipt_review"] ?? row.fields["receipt"],
                  let receipt = try? JSONDecoder().decode(NestReceiptScan.self, from: Data(data.utf8)) else { return nil }
            let identity = row.fields["finance.receipt_sha256"] ?? row.id.uuidString
            guard seen.insert(identity).inserted else { return nil }
            return receipt
        }
    }

    private var prices: [FinanceShoppingRules.Price] {
        receipts.flatMap { receipt in
            receipt.lines.compactMap { line in
                guard !line.name.isEmpty, !receipt.merchant.isEmpty, FinanceRules.date(receipt.date) != nil,
                      NSLocale.isoCurrencyCodes.contains(receipt.currency), let amount = NestReceiptScan.amount(line.unitPrice),
                      amount >= 0 else { return nil }
                return FinanceShoppingRules.Price(title: line.name, merchant: receipt.merchant, date: receipt.date,
                                                  currency: receipt.currency, amount: amount)
            }
        }
    }

    private var latestPrices: [FinanceShoppingRules.Price] {
        let matched = prices.filter { $0.currency == currency && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        let groups = Dictionary(grouping: matched) {
            FinanceShoppingRules.key($0.title) + "\u{001f}" + FinanceShoppingRules.key($0.merchant)
        }
        return groups.values.compactMap { $0.max { $0.date < $1.date } }
            .sorted { ($0.title, $0.amount, $0.merchant) < ($1.title, $1.amount, $1.merchant) }
    }

    private var suggestions: [Suggestion] {
        let today = Date()
        let key = FinanceShoppingRules.key
        let productsByName = Dictionary(grouping: products, by: { key($0.title) })
        var dates: [String: [String]] = [:]
        var titles: [String: String] = [:]
        for receipt in receipts {
            for line in receipt.lines where (NestReceiptScan.amount(line.amount) ?? 0) >= 0 {
                let name = key(line.name)
                guard !name.isEmpty else { continue }
                dates[name, default: []].append(receipt.date)
                titles[name] = line.name
            }
        }
        for item in shopping where item.fields[Field.done] == "true" {
            let name = key(item.title)
            titles[name] = item.title
            dates[name, default: []].append(item.fields["finance.purchased_on"] ?? item.fields[Field.date] ?? FinanceRules.day(item.updatedAt))
        }
        for product in products {
            let name = key(product.title)
            titles[name] = product.title
            for movement in HouseholdRules.children(of: product, stock) where movement.householdKind == "stockMovement" {
                guard ((try? HouseholdRules.quantity(movement.h("quantity"))) ?? 0) > 0 else { continue }
                dates[name, default: []].append(movement.h("date"))
            }
        }
        return titles.compactMap { name, title in
            let candidate = productsByName[name] ?? []
            let product = candidate.count == 1 ? candidate.first : nil
            guard !active.contains(where: { row in
                key(row.title) == name || product.map { p in row.fields[Field.stockID] == p.id.uuidString } == true
            }) else { return nil }
            let knownDates = dates[name] ?? []
            let interval = FinanceShoppingRules.medianInterval(knownDates, now: today)
            let last = knownDates.compactMap { FinanceRules.date($0) }.filter { FinanceRules.day($0) <= FinanceRules.day(today) }.max()
            let due = interval.flatMap { days in last.flatMap { Calendar.autoupdatingCurrent.date(byAdding: .day, value: days, to: $0) } }
                .map { FinanceRules.day($0) <= FinanceRules.day(today) } ?? false
            let missing: Decimal = product.map { p in
                max(0, ((try? HouseholdRules.quantity(p.h("minimum"))) ?? 0) - HouseholdRules.total(p, stock))
            } ?? 0
            guard interval != nil || missing > 0 else { return nil }
            return Suggestion(id: name, title: title, quantity: missing > 0 ? FinanceRules.wire(missing) : "",
                              unit: product?.h("unit") ?? "", productID: product?.id.uuidString ?? "", low: missing > 0, due: due)
        }.sorted { ($0.low ? 0 : 1, $0.due ? 0 : 1, $0.title) < ($1.low ? 0 : 1, $1.due ? 0 : 1, $1.title) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section(tr("suggestions")) {
                    Text(tr("suggestionHint")).foregroundStyle(.secondary)
                    if suggestions.isEmpty { Text(tr("noHistory")).foregroundStyle(.secondary) }
                    ForEach(suggestions) { idea in
                        Button {
                            var row = NestRecord(module: .shopping, title: idea.title)
                            row.fields = [Field.quantity: idea.quantity, Field.unit: idea.unit, Field.stockID: idea.productID]
                            onSuggestion(row)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(idea.title)
                                if idea.low { Text(tr("lowStock")).font(.footnote).foregroundStyle(.secondary) }
                                else if idea.due { Text(tr("dueForPurchase")).font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Section(tr("priceHistory")) {
                    Picker(tr("currency"), selection: $currency) {
                        ForEach(Array(Set(prices.map(\.currency) + [store.settings.currency])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    TextField(tr("search"), text: $query)
                    if latestPrices.isEmpty { Text(tr("empty")).foregroundStyle(.secondary) }
                    ForEach(latestPrices.prefix(100)) { price in
                        LabeledContent {
                            Text(FinanceRules.display(price.amount, locale: locale, currency: price.currency))
                        } label: {
                            VStack(alignment: .leading) {
                                Text(price.title)
                                Text(price.merchant + " · " + price.date).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section(tr("basket")) {
                    Text(tr("priceHint")).font(.footnote).foregroundStyle(.secondary)
                    let estimate = FinanceShoppingRules.basket(
                        items: active.map { ($0.title, $0.fields[Field.quantity, default: ""], $0.fields[Field.unit, default: ""]) },
                        prices: prices, currency: currency)
                    LabeledContent("\(estimate.matched) / \(estimate.active)", value: FinanceRules.display(estimate.amount, locale: locale, currency: currency))
                }
                Section(tr("categoryTotals")) {
                    Picker(tr("period"), selection: $period) {
                        Text(tr("all")).tag("")
                        ForEach(Array(Set(receipts.map { String($0.date.prefix(7)) }.filter { !$0.isEmpty })).sorted(by: >), id: \.self) { Text($0).tag($0) }
                    }
                    let groups = Dictionary(products.map { (FinanceShoppingRules.key($0.title), $0.h("category")) }, uniquingKeysWith: { first, _ in first })
                        .merging(Dictionary(shopping.map { (FinanceShoppingRules.key($0.title), $0.fields[Field.category, default: ""]) }.filter { !$0.1.isEmpty },
                                            uniquingKeysWith: { first, _ in first })) { _, rhs in rhs }
                    let totals = FinanceShoppingRules.categoryTotals(receipts.filter { period.isEmpty || $0.date.hasPrefix(period + "-") },
                                                                    currency: currency, groups: groups)
                    ForEach(totals.keys.sorted(), id: \.self) { group in
                        LabeledContent(group.isEmpty ? tr("uncategorized") : group,
                                       value: FinanceRules.display(totals[group] ?? 0, locale: locale, currency: currency))
                    }
                }
            }
            .navigationTitle(tr("shoppingInsights"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } } }
            .onAppear { if currency.isEmpty { currency = store.settings.currency } }
        }
    }
}
