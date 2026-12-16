import SwiftUI

@MainActor
struct FinanceReceiptStockView: View {
    private typealias Field = FinanceModuleView.Field
    private struct Selection {
        var active = false
        var product = ""
        var quantity = ""
        var unit = ""
        var hasExpiry = false
        var expiry = Date()
    }

    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var selections: [UUID: Selection] = [:]
    @State private var failure = false
    let purchase: NestRecord

    private func tr(_ key: String) -> String { NestText.value("finance." + key, locale: locale, table: "Finance") }
    private var receipt: NestReceiptScan? {
        purchase.fields["finance.receipt_review"].flatMap { try? JSONDecoder().decode(NestReceiptScan.self, from: Data($0.utf8)) }
    }
    private var stock: [NestRecord] { store.records(in: .stock) }
    private var products: [NestRecord] { stock.filter { $0.householdKind == "record" } }
    private var receiptID: String { purchase.fields["finance.receipt_sha256"] ?? purchase.id.uuidString }
    private var receivedBefore: Bool {
        (stock + store.records(in: .shopping) + store.records(in: .documents)).contains {
            $0.fields["finance.stock_receipt_id"] == receiptID
        }
    }
    private let newProduct = "__new"

    var body: some View {
        NavigationStack {
            Form {
                if receivedBefore {
                    Text(tr("duplicate")).foregroundStyle(.secondary)
                } else if let receipt {
                    Text(tr("stockHint")).foregroundStyle(.secondary)
                    ForEach(receipt.lines.filter { !$0.name.isEmpty }) { line in
                        Section(line.name) {
                            Toggle(tr("includeLine"), isOn: input(line.id, \.active))
                            if selections[line.id]?.active == true {
                                Picker(tr("stock"), selection: input(line.id, \.product)) {
                                    Text(tr("noStock")).tag("")
                                    Text(tr("newStock")).tag(newProduct)
                                    ForEach(products) { Text($0.title).tag($0.id.uuidString) }
                                }
                                TextField(tr("quantity"), text: input(line.id, \.quantity)).keyboardType(.decimalPad)
                                if selections[line.id]?.product == newProduct {
                                    TextField(tr("unit"), text: input(line.id, \.unit))
                                } else if let selected = products.first(where: { $0.id.uuidString == selections[line.id]?.product }) {
                                    LabeledContent(tr("unit"), value: selected.fields["unit", default: ""])
                                }
                                Toggle(tr("expiry"), isOn: input(line.id, \.hasExpiry))
                                if selections[line.id]?.hasExpiry == true {
                                    DatePicker(tr("expiry"), selection: input(line.id, \.expiry), displayedComponents: .date)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(tr("stockReceipt"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("save"), action: confirm).disabled(receivedBefore || !selections.values.contains { $0.active })
                }
            }
            .onAppear {
                for line in receipt?.lines ?? [] where selections[line.id] == nil {
                    let match = products.first { $0.title.caseInsensitiveCompare(line.name) == .orderedSame }
                    let qty = line.quantity.isEmpty ? "1" : line.quantity
                    selections[line.id] = Selection(product: match?.id.uuidString ?? "", quantity: qty.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? "."))
                }
            }
            .alert(tr("error"), isPresented: $failure) { Button(tr("ok"), role: .cancel) {} } message: { Text(tr("failure")) }
        }
    }

    private func input<T>(_ id: UUID, _ key: WritableKeyPath<Selection, T>) -> Binding<T> {
        Binding(get: { (selections[id] ?? Selection())[keyPath: key] }, set: {
            var value = selections[id] ?? Selection()
            value[keyPath: key] = $0
            selections[id] = value
        })
    }

    private func confirm() {
        guard !receivedBefore, let receipt else { failure = true; return }
        var freshProducts: [NestRecord] = []
        var writes: [NestRecord] = []
        var amounts: [UUID: Decimal] = [:]
        let currentDay = FinanceRules.day(Date())
        let seen = receipt.date.isEmpty ? currentDay : receipt.date
        guard FinanceRules.date(seen) != nil, seen <= currentDay else { failure = true; return }
        do {
            for line in receipt.lines {
                guard let form = selections[line.id], form.active else { continue }
                guard let quantity = FinanceRules.parse(form.quantity, locale: locale), quantity > 0 else { throw NestDataError.invalidRecord }
                let product: NestRecord
                if form.product == newProduct {
                    let unit = form.unit.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let existing = (products + freshProducts).first(where: {
                        $0.title.caseInsensitiveCompare(line.name) == .orderedSame && $0.fields["unit"] == unit
                    }) { product = existing } else {
                        var created = HouseholdSchema.newRoot(.stock)
                        created.title = line.name
                        created.fields["unit"] = unit
                        try HouseholdSchema.validate(created, siblings: stock + freshProducts)
                        freshProducts.append(created)
                        product = created
                    }
                } else {
                    guard let chosen = products.first(where: { $0.id.uuidString == form.product }) else { throw NestDataError.invalidRecord }
                    product = chosen
                }
                var batch = HouseholdSchema.newChild("stockBatch", product)
                batch.fields["received"] = seen
                batch.fields["quantity"] = HouseholdRules.number(quantity)
                batch.fields["finance.stock_receipt_id"] = receiptID
                if form.hasExpiry { batch.fields["expires"] = FinanceRules.day(form.expiry) }
                try HouseholdSchema.validate(batch, siblings: stock + freshProducts + writes)
                writes.append(batch)
                writes.append(HouseholdRules.movement(product: product, batch: batch, date: seen, delta: quantity))
                amounts[product.id, default: 0] += quantity
            }
            guard !writes.isEmpty else { throw NestDataError.invalidRecord }
            for var row in store.records(in: .shopping) where row.fields[Field.done] != "true" {
                guard let id = row.fields[Field.stockID].flatMap(UUID.init(uuidString:)),
                      let total = amounts.removeValue(forKey: id),
                      let wanted = Decimal(string: row.fields[Field.quantity, default: "1"], locale: Locale(identifier: "en_US_POSIX"))
                else { continue }
                if wanted <= total { row.fields[Field.done] = "true" }
                else { row.fields[Field.quantity] = FinanceRules.wire(wanted - total) }
                writes.append(row)
            }
            // Commit the purchase marker alongside stock and movements. It survives later stock deletions.
            guard var current = store.records(in: purchase.module).first(where: { $0.id == purchase.id })
            else { throw NestDataError.invalidRecord }
            do {
                if let change = writes.firstIndex(where: { $0.id == purchase.id }) {
                    writes[change].fields["finance.stock_receipt_id"] = receiptID
                } else {
                    current.fields["finance.stock_receipt_id"] = receiptID
                    writes.append(current)
                }
            }
            try store.transact(upserting: freshProducts + writes, deleting: [])
            dismiss()
        } catch { failure = true }
    }
}
