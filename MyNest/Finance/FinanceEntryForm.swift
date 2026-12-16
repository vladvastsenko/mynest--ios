import CryptoKit
import Charts
import SwiftUI

@MainActor
struct FinanceEntryForm: View {
    private typealias Field = FinanceModuleView.Field
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NestRecord
    @State private var amount: String
    @State private var currency: String
    @State private var day: Date
    @State private var staged: [NestAttachment] = []
    @State private var error: String?
    let afterSave: () -> Void

    init(record: NestRecord, afterSave: @escaping () -> Void) {
        _draft = State(initialValue: record)
        _amount = State(initialValue: record.amount.map(FinanceRules.wire) ?? "")
        _currency = State(initialValue: record.currency ?? "")
        _day = State(initialValue: record.fields[Field.date].flatMap { FinanceRules.date($0) } ?? record.createdAt)
        self.afterSave = afterSave
    }

    private var stockItems: [NestRecord] { store.records(in: .stock).filter { $0.householdKind == "record" } }

    private func tr(_ key: String) -> String { NestText.value("finance." + key, locale: locale, table: "Finance") }
    private var kind: String { draft.fields[Field.kind, default: ""] }
    private var meter: Bool { draft.module == .utilities && kind == "meter" }
    private var bill: Bool { draft.module == .utilities && kind == "bill" }
    private var shopping: Bool { draft.module == .shopping }
    private var projected: Bool { draft.module == .expenses && (draft.fields["sourceID"] != nil || draft.fields["sourceId"] != nil) }
    private var localeCurrency: String { store.settings.currency }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { draft.fields[key, default: ""] }, set: { draft.fields[key] = $0 })
    }
    private func toggle(_ key: String) -> Binding<Bool> {
        Binding(get: { draft.fields[key] == "true" }, set: { draft.fields[key] = $0 ? "true" : "false" })
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(tr("title"), text: $draft.title).disabled(projected).accessibilityIdentifier("finance-title")
                if !meter && !shopping {
                    DatePicker(tr("date"), selection: $day, displayedComponents: .date).disabled(projected)
                }
                if !meter {
                    TextField(tr("category"), text: field(Field.category))
                    if !projected {
                        TextField(tr("amount"), text: $amount).keyboardType(.decimalPad).accessibilityIdentifier("finance-amount")
                        Picker(tr("currency"), selection: $currency) {
                            Text(localeCurrency).tag("")
                            ForEach(NSLocale.isoCurrencyCodes.sorted(), id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                if shopping {
                    TextField(tr("group"), text: field(Field.group))
                    TextField(tr("quantity"), text: field(Field.quantity)).keyboardType(.decimalPad)
                    if !stockItems.isEmpty {
                        Picker(tr("stock"), selection: field(Field.stockID)) {
                            Text(tr("noStock")).tag("")
                            ForEach(stockItems) { Text($0.title).tag($0.id.uuidString) }
                        }.onChange(of: draft.fields[Field.stockID]) { _, newID in
                            if let product = stockItems.first(where: { $0.id.uuidString == newID }) {
                                draft.fields[Field.unit] = product.fields["unit", default: ""]
                            }
                        }
                    }
                    TextField(tr("unit"), text: field(Field.unit))
                        .disabled(!draft.fields[Field.stockID, default: ""].isEmpty)
                    Toggle(tr("favorite"), isOn: toggle(Field.favorite))
                    Toggle(tr("markBought"), isOn: toggle(Field.done))
                    if !amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Toggle(tr("addExpense"), isOn: $draft.addToExpenses).accessibilityIdentifier("finance-add-expense")
                    }
                    Section(tr("receipt")) {
                        NestCaptureButton(kind: .receipt, onUse: useReceipt)
                        if let count = draft.fields["finance.receipt_line_count"], count != "0" {
                            Text(tr("receiptLines") + ": " + count)
                        }
                        ForEach(draft.attachments, id: \.id) { attachment in
                            Text(attachment.filename).foregroundStyle(.secondary)
                        }
                    }
                }
                if meter { TextField(tr("unit"), text: field(Field.unit)) }
                if bill {
                    Stepper(value: integer(Field.months, fallback: 0), in: 0...120) {
                        Text(tr("repeatMonths") + ": " + draft.fields[Field.months, default: "0"])
                    }
                    Stepper(value: integer(Field.remind, fallback: 3), in: 0...365) {
                        Text(tr("remindDays") + ": " + draft.fields[Field.remind, default: "3"])
                    }
                    Toggle(tr("inactive"), isOn: toggle(Field.inactive))
                }
                if draft.module == .expenses && kind != "budget" { Toggle(tr("excluded"), isOn: toggle(Field.hidden)) }
                TextField(tr("notes"), text: $draft.notes, axis: .vertical)
            }
            .navigationTitle(tr("edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("save"), action: save).accessibilityIdentifier("finance-save") }
            }
            .alert(tr("error"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(tr("ok"), role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
        .onAppear {
            if let qty = draft.fields[Field.quantity] { draft.fields[Field.quantity] = qty.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".") }
            if let stored = draft.amount {
                amount = FinanceRules.wire(stored).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
            }
        }
        .onDisappear {
            for attachment in staged { try? store.discardUnreferencedAttachment(attachment) }
        }
    }

    private func integer(_ key: String, fallback: Int) -> Binding<Int> {
        Binding(get: { Int(draft.fields[key, default: String(fallback)]) ?? fallback }, set: { draft.fields[key] = String($0) })
    }

    private func useReceipt(_ output: NestCaptureResult) throws {
        if let shot = output.photo {
            let hash = SHA256.hash(data: shot).map { String(format: "%02x", $0) }.joined()
            let duplicated = store.records(in: .shopping).contains { $0.id != draft.id && $0.fields["finance.receipt_sha256"] == hash }
            guard !duplicated else { throw ReceiptAlreadySaved(message: tr("duplicate")) }
            if draft.fields["finance.receipt_sha256"] != hash {
                let imported = try output.withPhotoURL { url in
                    try store.importAttachment(from: url, contentType: "public.jpeg")
                }
                if let imported { staged.append(imported); draft.attachments.append(imported) }
                draft.fields["finance.receipt_sha256"] = hash
            }
        }
        let receipt = output.receipt
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.title = receipt.merchant }
        if let scannedDate = FinanceRules.date(receipt.date) { day = scannedDate }
        if !receipt.currency.isEmpty, NSLocale.isoCurrencyCodes.contains(receipt.currency) { currency = receipt.currency }
        if !receipt.total.isEmpty { amount = receipt.total.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".") }
        if let json = try? JSONEncoder().encode(receipt), let value = String(data: json, encoding: .utf8) {
            draft.fields["finance.receipt_review"] = value
        }
        draft.fields["finance.receipt_line_count"] = String(receipt.lines.count)
    }

    private func save() {
        var row = draft
        row.title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !row.title.isEmpty else { error = tr("failure"); return }
        if !meter {
            let code = currency.isEmpty ? localeCurrency : currency
            if !projected {
                let value = FinanceRules.money(amount, currency: code, locale: locale)
                if (bill || !shopping || !amount.isEmpty) && value == nil { error = tr("invalidAmount"); return }
                row.amount = value
                row.currency = value == nil ? nil : code
            }
            let old = row.fields[Field.date]
            let new = FinanceRules.day(day)
            if !bill && !shopping && kind != "budget" && new > FinanceRules.day(Date()) { error = tr("futureDate"); return }
            row.fields[Field.date] = new
            if bill && old != new { row.fields[Field.anchor] = String(Int(new.suffix(2)) ?? 1) }
            if bill && row.fields[Field.anchor] == nil { row.fields[Field.anchor] = String(Int(new.suffix(2)) ?? 1) }
        }
        if shopping {
            let qty = row.fields[Field.quantity, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if !qty.isEmpty {
                guard let value = FinanceRules.parse(qty, locale: locale), value > 0 else { error = tr("invalidAmount"); return }
                row.fields[Field.quantity] = FinanceRules.wire(value)
            }
            if row.amount == nil { row.addToExpenses = false }
            let product = row.fields[Field.stockID, default: ""]
            if !product.isEmpty && row.fields[Field.done] != "true" && store.records(in: .shopping).contains(where: {
                $0.id != row.id && $0.fields[Field.stockID] == product && $0.fields[Field.done] != "true"
            }) { error = tr("stockDuplicate"); return }
        }
        if kind == "budget" {
            let period = row.fields[Field.date]?.prefix(7)
            if store.records(in: .expenses).contains(where: {
                $0.id != row.id && $0.fields[Field.kind] == "budget" && $0.currency == row.currency &&
                $0.fields[Field.category, default: ""] == row.fields[Field.category, default: ""] &&
                $0.fields[Field.date]?.prefix(7) == period
            }) { error = tr("duplicate"); return }
        }
        do {
            try store.upsert(row)
            afterSave()
        } catch { self.error = tr("failure") }
    }
}

private struct ReceiptAlreadySaved: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
struct FinanceMeterView: View {
    private typealias Field = FinanceModuleView.Field
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var reading: NestRecord?
    @State private var removing: NestRecord?
    @State private var error = false
    let meter: NestRecord

    private func tr(_ key: String) -> String { NestText.value("finance." + key, locale: locale, table: "Finance") }
    private var readings: [NestRecord] {
        store.records(in: .utilities).filter { $0.fields[Field.meter] == meter.id.uuidString }
            .sorted { $0.fields[Field.date, default: ""] < $1.fields[Field.date, default: ""] }
    }
    private struct MeterPoint: Identifiable { let id: UUID; let day: String; let value: Decimal }
    private var changes: [MeterPoint] {
        zip(readings, readings.dropFirst()).compactMap { previous, current in
            guard let before = decimal(previous), let after = decimal(current) else { return nil }
            return MeterPoint(id: current.id, day: current.fields[Field.date, default: ""], value: after - before)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !changes.isEmpty {
                    Section(tr("consumption")) {
                        Chart(changes) { point in
                            LineMark(x: .value(tr("date"), point.day),
                                     y: .value(tr("consumption"), NSDecimalNumber(decimal: point.value).doubleValue))
                        }.frame(minHeight: 140)
                    }
                }
                Section(tr("readings")) {
                    if readings.isEmpty { Text(tr("empty")).foregroundStyle(.secondary) }
                    ForEach(Array(readings.reversed())) { row in readingRow(row) }
                }
            }
            .navigationTitle(meter.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(tr("add"), systemImage: "plus") {
                        var row = NestRecord(module: .utilities, title: meter.title)
                        row.fields = [Field.kind: "reading", Field.meter: meter.id.uuidString]
                        reading = row
                    }
                }
            }
            .sheet(item: $reading) { row in
                FinanceReadingEditor(record: row, others: readings) {
                    reading = nil
                }
            }
            .alert(tr("delete"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
                Button(tr("delete"), role: .destructive) {
                    if let row = removing { do { try store.delete(row) } catch { self.error = true } }
                    removing = nil
                }
                Button(tr("cancel"), role: .cancel) { removing = nil }
            }
            .alert(tr("error"), isPresented: $error) { Button(tr("ok"), role: .cancel) {} } message: { Text(tr("failure")) }
        }
    }

    private func readingRow(_ row: NestRecord) -> some View {
        let recorded = row.fields[Field.date, default: ""]
        let value = decimal(row).map { FinanceRules.display($0, locale: locale) } ?? "–"
        let unit = meter.fields[Field.unit, default: ""]
        let formatted = [value, unit].filter { !$0.isEmpty }.joined(separator: " ")
        return Button { reading = row } label: {
            VStack(alignment: .leading) {
                Text(recorded)
                Text(formatted).foregroundStyle(.secondary)
            }
        }.swipeActions { Button(tr("delete"), role: .destructive) { removing = row } }
    }

    private func decimal(_ row: NestRecord) -> Decimal? {
        row.fields[Field.reading].flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
    }
}

@MainActor
private struct FinanceReadingEditor: View {
    private typealias Field = FinanceModuleView.Field
    @EnvironmentObject private var store: NestStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date = Date()
    @State private var text = ""
    @State private var failed = false
    let record: NestRecord
    let others: [NestRecord]
    let afterSave: () -> Void

    private func tr(_ key: String) -> String { NestText.value("finance." + key, locale: locale, table: "Finance") }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(tr("date"), selection: $date, in: ...Date(), displayedComponents: .date)
                TextField(tr("reading"), text: $text).keyboardType(.decimalPad)
            }
            .navigationTitle(tr("reading"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("save"), action: save) }
            }
            .onAppear {
                date = record.fields[Field.date].flatMap { FinanceRules.date($0) } ?? Date()
                text = record.fields[Field.reading, default: ""].replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
            }
            .alert(tr("error"), isPresented: $failed) { Button(tr("ok"), role: .cancel) {} } message: { Text(tr("invalidReading")) }
        }
    }

    private func save() {
        guard let amount = FinanceRules.parse(text, locale: locale), amount >= 0 else { failed = true; return }
        let day = FinanceRules.day(date)
        let values = others.filter { $0.id != record.id }.compactMap { row -> (day: String, reading: Decimal)? in
            guard let key = row.fields[Field.date], let raw = row.fields[Field.reading],
                  let parsed = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            return (key, parsed)
        }
        guard FinanceRules.meterValuesAreValid(values + [(day, amount)]) else { failed = true; return }
        var update = record
        update.fields[Field.date] = day
        update.fields[Field.reading] = FinanceRules.wire(amount)
        do { try store.upsert(update); afterSave() } catch { failed = true }
    }
}
