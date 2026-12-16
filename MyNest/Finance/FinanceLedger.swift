import Foundation

/// Keeps independent source records intact, but counts a reviewed original receipt once.
enum FinanceLedger {
    private struct ReceiptIdentity {
        let key: String
        let amount: Decimal
        let currency: String
    }

    static func effective(_ expenses: [NestRecord], sources: [NestRecord]) -> [NestRecord] {
        let byID = Dictionary(sources.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let documents = byID.filter { $0.value.module == .documents }
        func original(_ row: NestRecord) -> ReceiptIdentity? {
            guard let json = row.fields["finance.receipt_review"] ?? row.fields["receipt"],
                  let review = try? JSONDecoder().decode(NestReceiptScan.self, from: Data(json.utf8)),
                  let amount = NestReceiptScan.amount(review.total), amount > 0,
                  NSLocale.isoCurrencyCodes.contains(review.currency)
            else { return nil }
            let checksum = row.fields["finance.receipt_sha256"]?.lowercased()
            let key = if let checksum, checksum.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil {
                "file:" + checksum
            } else { "record:" + row.id.uuidString }
            return ReceiptIdentity(key: key, amount: amount, currency: review.currency)
        }
        let originals = documents.compactMapValues(original)
        struct Entry {
            var expense: NestRecord
            let identity: ReceiptIdentity
            let priority: Int
        }
        var canonical: [String: Entry] = [:]
        var standalone: [NestRecord] = []
        for expense in expenses {
            let source = expense.fields["sourceID"].flatMap { byID[$0] }
            let documentID = source?.fields["documentID"] ?? expense.fields["documentID"]
            let receipt = source.flatMap(original) ?? documentID.flatMap { originals[$0] }
            guard let receipt else { standalone.append(expense); continue }
            let priority = source?.module == .documents ? 0 : source?.module == .shopping ? 1 : 2
            let grouped = canonical[receipt.key]
            if let grouped, (grouped.priority, grouped.expense.id.uuidString) <= (priority, expense.id.uuidString) { continue }
            var display = expense
            display.amount = receipt.amount
            display.currency = receipt.currency
            canonical[receipt.key] = Entry(expense: display, identity: receipt, priority: priority)
        }
        return standalone + canonical.values.map(\.expense)
    }
}
