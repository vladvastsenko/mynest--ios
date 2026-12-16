import Foundation
import CoreFoundation

struct NestReceiptLine: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var quantity = ""
    var unitPrice = ""
    var amount = ""
}

struct NestReceiptScan: Codable, Equatable, Sendable {
    var merchant = ""
    var date = ""
    var currency = ""
    var total = ""
    var lines: [NestReceiptLine] = []

    var hasAmountMismatch: Bool {
        guard let total = Self.amount(total), !lines.isEmpty else { return false }
        let amounts = lines.compactMap { Self.amount($0.amount) }
        return amounts.count == lines.count && amounts.reduce(Decimal.zero, +) != total
    }

    func validated() -> NestReceiptScan? {
        var review = self
        review.merchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        review.date = date.trimmingCharacters(in: .whitespacesAndNewlines)
        review.currency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !review.date.isEmpty {
            let time = ISO8601DateFormatter()
            time.formatOptions = [.withFullDate]
            guard let value = time.date(from: review.date), time.string(from: value) == review.date else { return nil }
        }
        let amounts = [total] + lines.flatMap { [$0.unitPrice, $0.amount] }
        let moneyPresent = amounts.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var fractionDigits: Int32 = 2
        var increment = 0.0
        if moneyPresent || !review.currency.isEmpty {
            guard NSLocale.isoCurrencyCodes.contains(review.currency),
                  CFNumberFormatterGetDecimalInfoForCurrencyCode(review.currency as CFString, &fractionDigits, &increment)
            else { return nil }
        }
        let scale = Int(fractionDigits)
        guard (0...4).contains(scale), lines.count <= 100 else { return nil }
        func money(_ string: String) -> String? {
            guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
            guard let amount = Self.amount(string) else { return nil }
            var input = amount
            var rounded = Decimal()
            NSDecimalRound(&rounded, &input, scale, .plain)
            var minor = rounded
            for _ in 0..<scale { minor *= 10 }
            guard rounded == amount, minor <= Decimal(Int64.max), minor >= Decimal(Int64.min) else { return nil }
            return NSDecimalNumber(decimal: amount).stringValue
        }
        guard let normalized = money(total) else { return nil }
        review.total = normalized
        for index in lines.indices {
            var line = lines[index]
            line.name = line.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.name.isEmpty, let price = money(line.unitPrice), let amount = money(line.amount) else { return nil }
            let units = line.quantity.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if !units.isEmpty {
                guard units.range(of: #"^[0-9]{1,9}(?:\.[0-9]{1,6})?$"#, options: .regularExpression) != nil,
                      let quantity = Decimal(string: units, locale: Locale(identifier: "en_US_POSIX")), quantity > 0 else { return nil }
                line.quantity = NSDecimalNumber(decimal: quantity).stringValue
            } else { line.quantity = "" }
            line.unitPrice = price
            line.amount = amount
            review.lines[index] = line
        }
        return review
    }

    static func amount(_ value: String) -> Decimal? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard cleaned.range(of: #"^-?\d{1,15}(?:\.\d{1,4})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }
}

struct NestCaptureResult: Sendable {
    var text = ""
    var barcode = ""
    var model = ""
    var serialNumber = ""
    var receipt = NestReceiptScan()
    /// A locally downsampled JPEG, not the original photo or its metadata.
    var photo: Data?
}

enum NestScanHints {
    static func plate(_ text: String, modelLabel: String, serialLabel: String) -> (model: String, serial: String) {
        func find(_ labels: [String]) -> String {
            let pattern = #"^\s*(?:"# + alternatives(labels) + #")\s*[:=]\s*([\p{L}\p{N}][\p{L}\p{N} ./_+\-]{0,79})\s*$"#
            return unique(lines(text).compactMap { first(pattern, in: $0)?.first })
        }
        return (find([modelLabel, "Model", "Model No.", "Type"]),
                find([serialLabel, "Serial number", "Serial No.", "S/N", "SN"]))
    }

    static func receipt(_ text: String, totalLabel: String, merchantLabel: String) -> NestReceiptScan {
        let rows = lines(text)
        let money = #"-?[0-9]+[.,][0-9]{2}"#
        let currencySuffix = #"\s*(?:\p{Sc}|[A-Z]{3})?\s*$"#
        let totalPattern = "^(?:" + alternatives([totalLabel, "Total"]) + #")\s*[:=]?\s*("# + money + ")" + currencySuffix
        let merchantPattern = "^(?:" + alternatives([merchantLabel, "Merchant", "Store"]) + #")\s*[:=]\s*(.+)$"#
        let lineAmountPattern = "(" + money + ")" + currencySuffix
        let detail = #"^(.+?)\s+(\d+(?:[.,]\d+)?)\s*[x×*]\s*("# + money + #")\s*$"#
        let iso = #"(?<!\d)(\d{4})[-./](\d{1,2})[-./](\d{1,2})(?!\d)"#
        let local = #"(?<!\d)(\d{1,2})([./-])(\d{1,2})\2(\d{4})(?!\d)"#
        let codes = #"(?<![\p{L}])(?:EUR|GBP|USD|SEK|NOK|DKK|PLN|CZK|HUF|RON|BGN|UAH|RUB|CHF|ISK|CAD|AUD)(?![\p{L}])"#
        var dates: [String] = []
        var currencies = groups(codes, in: text).compactMap { $0.values.first?.uppercased() }
        if text.contains("€") { currencies.append("EUR") }
        if text.contains("£") { currencies.append("GBP") }
        for row in rows {
            for match in groups(iso, in: row) {
                if let year = Int(match.values[1]), let month = Int(match.values[2]), let day = Int(match.values[3]),
                   let value = date(year, month, day) { dates.append(value) }
            }
            for match in groups(local, in: row) {
                guard let a = Int(match.values[1]), let b = Int(match.values[3]), let year = Int(match.values[4]),
                      a > 12 || b > 12 || a == b else { continue }
                if let value = date(year, a > 12 ? b : a, a > 12 ? a : b) { dates.append(value) }
            }
        }
        let end = rows.firstIndex { first(totalPattern, in: $0) != nil } ?? rows.count
        let parsedLines = rows.prefix(end).compactMap { row -> NestReceiptLine? in
            guard first(merchantPattern, in: row) == nil, first(iso, in: row) == nil, first(local, in: row) == nil,
                  let match = groups(lineAmountPattern, in: row).first,
                  let range = Range(match.range, in: row) else { return nil }
            let name = row[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":")))
            guard name.count <= 180, name.contains(where: { $0.isLetter }) else { return nil }
            if let parts = first(detail, in: name), parts.count == 3 {
                return .init(name: parts[0], quantity: normalize(parts[1]), unitPrice: normalize(parts[2]), amount: normalize(match.values[1]))
            }
            return .init(name: name, amount: normalize(match.values[1]))
        }
        return .init(
            merchant: unique(rows.compactMap { first(merchantPattern, in: $0)?.first }),
            date: unique(dates),
            currency: unique(currencies),
            total: unique(rows.compactMap { first(totalPattern, in: $0)?.first }.map(normalize)),
            lines: Array(parsedLines.prefix(100))
        )
    }

    private static func lines(_ text: String) -> [String] {
        Array(text.prefix(500_000).split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(500))
    }

    private static func alternatives(_ labels: [String]) -> String {
        Set(labels.filter { !$0.isEmpty }).sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    }

    private static func groups(_ pattern: String, in text: String) -> [(range: NSRange, values: [String])] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (match.range, (0..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { String(text[$0]) } ?? "" })
        }
    }

    private static func first(_ pattern: String, in text: String) -> [String]? {
        groups(pattern, in: text).first.map { Array($0.values.dropFirst()) }
    }

    private static func normalize(_ value: String) -> String { value.replacingOccurrences(of: ",", with: ".") }

    private static func unique(_ values: [String]) -> String {
        let nonempty = Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return nonempty.count == 1 ? nonempty.first ?? "" : ""
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> String? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
