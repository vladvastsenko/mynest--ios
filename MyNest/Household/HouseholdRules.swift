import Foundation

/// Calendar dates are carried as sortable local Gregorian strings, deliberately not UTC instants.
enum HouseholdRules {
    enum Problem: String, Error {
        case title = "Enter a name."
        case details = "Check the entered values."
        case amount = "Enter a valid non-negative amount."
        case stock = "There is not enough stock for this date."
        case units = "The unit cannot be changed while stock batches exist."
        case odometer = "The odometer must agree with the vehicle's other readings."
        case barcode = "This barcode is already assigned to another product."
        case date = "Check the date."
        case missing = "A linked record is no longer available."
    }

    static let vehicleTypes = ["car", "motorcycle", "moped", "electric", "other"]
    static let vehicleKinds = ["mileage", "service", "repair", "oil", "filter", "belt", "tyres", "insurance", "inspection", "fuel", "charge", "other"]
    static let petKinds = ["vaccine", "feeding", "vet"]
    static let petRepeats = ["none", "daily", "weekly", "monthly", "yearly"]

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static var today: String { iso(Date()) }

    static func date(_ text: String) -> Date? {
        let p = text.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p.map(\.count) == [4, 2, 2],
            let y = Int(p[0]), (1...9999).contains(y), let m = Int(p[1]), let d = Int(p[2]),
            let date = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
            iso(date) == text else { return nil }
        return date
    }

    static func iso(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func adding(_ component: Calendar.Component, _ step: Int, to value: String) -> String? {
        guard let original = date(value), let result = calendar.date(byAdding: component, value: step, to: original) else { return nil }
        return iso(result)
    }

    static func quantity(_ raw: String, positive: Bool = false) throws -> Decimal {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard value.range(of: #"^[0-9]{1,15}(\.[0-9]{1,6})?$"#, options: .regularExpression) != nil,
              value.filter(\.isNumber).count <= 15,
              let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
              !positive || decimal > 0 else { throw Problem.amount }
        return decimal
    }

    static func number(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }

    /// FEFO, then earliest arrival, then stable ID. A failure never produces a partial set of writes.
    static func consume(_ product: NestRecord, quantity raw: String, date: String, records: [NestRecord]) throws -> [NestRecord] {
        var remaining = try quantity(raw, positive: true)
        let batches = children(of: product, records).filter { $0.householdKind == "stockBatch" && $0.h("received") <= date }
            .sorted {
                let left = $0.h("expires").isEmpty ? "9999-12-31" : $0.h("expires")
                let right = $1.h("expires").isEmpty ? "9999-12-31" : $1.h("expires")
                return (left, $0.h("received"), $0.id.uuidString) < (right, $1.h("received"), $1.id.uuidString)
            }
        var changes: [NestRecord] = []
        for var batch in batches where remaining > 0 {
            let stored = try quantity(batch.h("quantity"))
            let deduction = min(stored, remaining)
            if deduction == 0 { continue }
            remaining -= deduction
            batch.fields["quantity"] = number(stored - deduction)
            changes += [batch, movement(product: product, batch: batch, date: date, delta: -deduction)]
        }
        guard remaining == 0 else { throw Problem.stock }
        return changes
    }

    static func movement(product: NestRecord, batch: NestRecord, date: String, delta: Decimal) -> NestRecord {
        var row = child("stockMovement", of: product)
        row.fields["batchID"] = batch.id.uuidString
        row.fields["date"] = date
        row.fields["quantity"] = number(delta)
        return row
    }

    static func total(_ product: NestRecord, _ records: [NestRecord]) -> Decimal {
        children(of: product, records).filter { $0.householdKind == "stockBatch" }.reduce(Decimal(0)) {
            $0 + ((try? quantity($1.h("quantity"))) ?? 0)
        }
    }

    static func estimatedDepletion(_ product: NestRecord, _ records: [NestRecord], today: String = HouseholdRules.today) -> String? {
        guard let todayDate = date(today), let earliest = adding(.day, -89, to: today) else { return nil }
        let count = total(product, records)
        if count <= 0 { return today }
        let uses = children(of: product, records).compactMap { movement -> (String, Decimal)? in
            guard movement.householdKind == "stockMovement",
                  earliest <= movement.h("date"), movement.h("date") <= today,
                  let amount = Decimal(string: movement.h("quantity"), locale: Locale(identifier: "en_US_POSIX")),
                  amount < 0 else { return nil }
            return (movement.h("date"), -amount)
        }
        let usedDays = Set(uses.map { $0.0 })
        guard usedDays.count >= 2, let first = usedDays.min().flatMap(date),
              let difference = calendar.dateComponents([.day], from: first, to: todayDate).day, difference >= 6 else { return nil }
        let consumed = uses.reduce(Decimal(0)) { $0 + $1.1 }
        var estimate = count * Decimal(difference + 1) / consumed
        var rounded = Decimal()
        NSDecimalRound(&rounded, &estimate, 0, .up)
        guard rounded <= 3650 else { return nil }
        return adding(.day, NSDecimalNumber(decimal: rounded).intValue, to: today)
    }

    /// Keep a single unfinished checklist row. Preserve user group/category and larger requests.
    static func shoppingShortage(product: NestRecord, required: Decimal, stock: [NestRecord], shopping: [NestRecord]) -> (upsert: NestRecord, delete: [NestRecord])? {
        let missing = max(0, required - total(product, stock))
        guard missing > 0 else { return nil }
        let links = shopping.filter { $0.h("finance.stock_id") == product.id.uuidString }
        let pending = links.filter { $0.h("finance.done") != "true" }.sorted { $0.createdAt < $1.createdAt }
        var row = pending.first ?? NestRecord(module: .shopping, title: product.title)
        let quantities = pending.compactMap { try? quantity($0.h("finance.quantity")) }
        row.fields["finance.quantity"] = number(max(missing, quantities.max() ?? 0))
        row.fields["finance.stock_id"] = product.id.uuidString
        row.fields["finance.unit"] = product.h("unit")
        row.fields["finance.done"] = "false"
        if pending.isEmpty {
            row.fields["finance.group"] = links.last?.fields["finance.group"]
            row.fields["finance.category"] = product.h("category")
        }
        return (row, Array(pending.dropFirst()))
    }

    static func documentLinkIDs(_ document: NestRecord) -> Set<String> {
        Set(document.h("linkedItems").split(separator: ",").map(String.init))
    }

    static func children(of parent: NestRecord, _ records: [NestRecord]) -> [NestRecord] {
        records.filter { $0.h("parentID") == parent.id.uuidString }
    }

    static func child(_ kind: String, of parent: NestRecord) -> NestRecord {
        var child = NestRecord(module: parent.module, title: parent.title)
        child.fields["kind"] = kind
        child.fields["parentID"] = parent.id.uuidString
        return child
    }

    static func odometerCandidate(_ text: String) -> String? {
        let expressions = [#"(?im)^\s*(?:ODO|Odometer|Mittarilukema|Пробег)\s*[:=]?\s*(\d{1,8})\s*(?:km|км)?\s*$"#,
                           #"^\s*(\d{1,8})\s*(?:km|км)?\s*$"#]
        for expression in expressions {
            guard let regex = try? NSRegularExpression(pattern: expression) else { continue }
            let values = Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match -> String? in
                guard let range = Range(match.range(at: 1), in: text) else { return nil }
                return String(text[range])
            })
            if values.count == 1 { return values.first }
            if values.count > 1 { return nil }
        }
        return nil
    }

    static func checkOdometer(_ record: NestRecord, _ history: [NestRecord]) -> Bool {
        guard let km = Int(record.h("km")) else { return record.h("km").isEmpty }
        guard (0...100_000_000).contains(km) else { return false }
        return history.filter { $0.id != record.id && $0.h("parentID") == record.h("parentID") && $0.householdKind == "vehicleLog" }.allSatisfy {
            guard let reading = Int($0.h("km")) else { return true }
            if $0.h("date") < record.h("date") { return reading <= km }
            if $0.h("date") > record.h("date") { return reading >= km }
            return true
        }
    }

    static func fuelConsumption(_ history: [NestRecord], type: String) -> Decimal? {
        var start: Int?
        var volume: Decimal = 0
        var distance = 0
        var total: Decimal = 0
        for row in history.filter({ $0.householdKind == "vehicleLog" && $0.h("type") == type }).sorted(by: {
            ($0.h("date"), Int($0.h("km")) ?? Int.max, $0.id.uuidString) < ($1.h("date"), Int($1.h("km")) ?? Int.max, $1.id.uuidString)
        }) {
            let km = Int(row.h("km"))
            if let begin = start, km == nil || (km ?? begin) < begin { start = nil; volume = 0 }
            if start != nil {
                guard let amount = try? quantity(row.h("quantity"), positive: true) else { return nil }
                volume += amount
            }
            if row.h("full") == "true", let km {
                if let begin = start, begin < km { distance += km - begin; total += volume }
                start = km; volume = 0
            }
        }
        return distance > 0 ? total * 100 / Decimal(distance) : nil
    }
}

extension NestRecord {
    func h(_ key: String) -> String { fields[key] ?? "" }
    var householdKind: String { h("kind").isEmpty ? "record" : h("kind") }
    var householdIsActive: Bool { h("active") != "false" }
}
