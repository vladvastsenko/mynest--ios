import Foundation
import CoreFoundation

enum FinanceRules {
    static func parse(_ raw: String, locale: Locale) -> Decimal? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let normalized = value.replacingOccurrences(of: separator, with: ".")
        guard normalized.range(of: #"^[+-]?[0-9]{1,14}(\.[0-9]{1,8})?$"#, options: .regularExpression) != nil
        else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func money(_ raw: String, currency: String, locale: Locale) -> Decimal? {
        let code = currency.uppercased()
        guard NSLocale.isoCurrencyCodes.contains(code), let value = parse(raw, locale: locale), value > 0 else { return nil }
        guard let digits = currencyFractionDigits(code) else { return nil }
        var rounded = Decimal()
        var copy = value
        NSDecimalRound(&rounded, &copy, digits, .plain)
        return rounded == value ? value : nil
    }

    static func currencyFractionDigits(_ currency: String) -> Int? {
        var digits: Int32 = 0
        var increment = 0.0
        guard CFNumberFormatterGetDecimalInfoForCurrencyCode(currency as CFString, &digits, &increment),
              (0...4).contains(digits) else { return nil }
        return Int(digits)
    }

    static func display(_ value: Decimal, locale: Locale, currency: String? = nil) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        if let currency {
            formatter.numberStyle = .currency
            formatter.currencyCode = currency
            if let digits = currencyFractionDigits(currency) {
                formatter.minimumFractionDigits = digits
                formatter.maximumFractionDigits = digits
            }
        } else {
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 8
        }
        let number = NSDecimalNumber(decimal: value)
        return formatter.string(from: number) ?? number.stringValue
    }

    static func wire(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }

    static func day(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let dateParts = civil.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", dateParts.year ?? 0, dateParts.month ?? 0, dateParts.day ?? 0)
    }

    static func date(_ day: String, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        guard let value = civil.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)),
              self.day(value, calendar: calendar) == day else { return nil }
        return value
    }

    static func nextDue(after original: String, months: Int, anchor: Int, calendar: Calendar = .autoupdatingCurrent) -> String? {
        guard (1...120).contains(months), (1...31).contains(anchor), let date = date(original, calendar: calendar) else { return nil }
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        guard let currentMonth = civil.dateInterval(of: .month, for: date)?.start,
              let nextMonth = civil.date(byAdding: .month, value: months, to: currentMonth),
              let validDays = civil.range(of: .day, in: .month, for: nextMonth),
              let due = civil.date(byAdding: .day, value: min(anchor, validDays.count) - 1, to: nextMonth) else { return nil }
        return day(due, calendar: calendar)
    }

    static func meterValuesAreValid(_ values: [(day: String, reading: Decimal)]) -> Bool {
        let sorted = values.sorted { $0.day < $1.day }
        guard Set(sorted.map { $0.day }).count == sorted.count, sorted.allSatisfy({ $0.reading >= 0 }) else { return false }
        return zip(sorted, sorted.dropFirst()).allSatisfy { $0.0.reading <= $0.1.reading }
    }

    static func csvField(_ value: String) -> String {
        var output = value
        if let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first, "=+-@".contains(first) { output = "'" + value }
        return "\"" + output.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
