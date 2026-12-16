import Foundation

enum FinanceForecast {
    struct Historical {
        let day: String
        let amount: Decimal
        let currency: String
        let category: String
        let scheduleSource: Bool
    }
    struct FuturePayment {
        let day: String
        let months: Int
        let anchor: Int
        let amount: Decimal
        let currency: String
        let category: String
    }
    struct Projection {
        let month: String
        let totals: [String: Decimal]
        let observedMonths: Int
    }

    static func project(history: [Historical], payments: [FuturePayment], currency: String, today: Date,
                        calendar: Calendar = .autoupdatingCurrent) -> Projection {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let current = civil.dateInterval(of: .month, for: today)?.start ?? today
        func month(_ date: Date) -> String { String(FinanceRules.day(date, calendar: calendar).prefix(7)) }
        let start = month(civil.date(byAdding: .month, value: -3, to: current) ?? current)
        let next = civil.date(byAdding: .month, value: 1, to: current) ?? current
        let target = month(next)
        let fullMonths = history.filter { entry in
            let key = String(entry.day.prefix(7))
            return entry.currency == currency && FinanceRules.date(entry.day, calendar: calendar) != nil && key >= start && key < month(current)
        }
        let sample = Set(fullMonths.map { String($0.day.prefix(7)) }).count
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        var totals: [String: Decimal] = [:]
        if sample > 0 {
            let grouped = Dictionary(grouping: fullMonths.filter { !$0.scheduleSource }, by: \.category)
            for (category, entries) in grouped {
                var raw = entries.map(\.amount).reduce(0, +) / Decimal(sample)
                var value: Decimal = 0
                NSDecimalRound(&value, &raw, formatter.maximumFractionDigits, .down)
                if value > 0 { totals[category] = value }
            }
        }
        // Only active schedules that land in the next calendar month, never double-count old paid bills.
        for payment in payments where payment.currency == currency && payment.amount > 0 {
            guard let due = FinanceRules.date(payment.day, calendar: calendar) else { continue }
            if month(due) == target { totals[payment.category, default: 0] += payment.amount; continue }
            guard payment.months > 0, month(due) < target,
                  let datedMonth = civil.dateInterval(of: .month, for: due)?.start,
                  let gap = civil.dateComponents([.month], from: datedMonth, to: next).month,
                  gap > 0 && gap % payment.months == 0,
                  (1...31).contains(payment.anchor)
            else { continue }
            totals[payment.category, default: 0] += payment.amount
        }
        return Projection(month: target, totals: totals, observedMonths: sample)
    }
}
