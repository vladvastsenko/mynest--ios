import Foundation

enum NestRecurrence: String, CaseIterable {
    case none, daily, weekly, monthly, yearly
    var titleKey: String { "repeat_" + rawValue }
}

enum NestCivilTime {
    static func calendar(timeZone: TimeZone = .current) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = .current
        return c
    }
    static func day(_ input: String, in c: Calendar = calendar()) -> Date? {
        let p = input.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]), (1900...2200).contains(y),
              let date = c.date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
              key(date, in: c) == input else { return nil }
        return c.startOfDay(for: date)
    }
    static func key(_ date: Date, in c: Calendar = calendar()) -> String {
        let p = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    static func clock(_ date: Date, in c: Calendar = calendar()) -> String {
        let p = c.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
    }
    static func combine(_ date: Date, clock: String, calendar c: Calendar = calendar()) -> Date? {
        let p = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        let ordinary = c.date(bySettingHour: h, minute: m, second: 0, of: date, matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        if let ordinary, c.isDate(ordinary, inSameDayAs: date),
           c.component(.hour, from: ordinary) == h, c.component(.minute, from: ordinary) == m {
            return ordinary
        }
        // java.time LocalDateTime.atZone advances a nonexistent time by the entire gap:
        // 03:30 becomes 04:30, not 04:00. Foundation may snap to the transition boundary.
        guard let interval = c.dateInterval(of: .day, for: date),
              let transition = c.timeZone.nextDaylightSavingTimeTransition(after: interval.start.addingTimeInterval(-1)),
              transition < interval.end else { return ordinary }
        let priorOffset = c.timeZone.secondsFromGMT(for: transition.addingTimeInterval(-1))
        let newOffset = c.timeZone.secondsFromGMT(for: transition)
        guard newOffset > priorOffset else { return ordinary }
        let neutral = NestCivilTime.calendar(timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
        var civil = c.dateComponents([.year, .month, .day], from: date)
        civil.hour = h
        civil.minute = m
        civil.second = 0
        guard let requested = neutral.date(from: civil) else { return ordinary }
        let gapStart = transition.addingTimeInterval(TimeInterval(priorOffset))
        let gapEnd = transition.addingTimeInterval(TimeInterval(newOffset))
        guard requested >= gapStart, requested < gapEnd else { return ordinary }
        return requested.addingTimeInterval(-TimeInterval(priorOffset))
    }
    static func offsets(_ raw: String) -> [Int]? {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let chunks = raw.split(separator: ",", omittingEmptySubsequences: false)
        let ints = chunks.compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard chunks.count <= 10, chunks.count == ints.count,
              ints.allSatisfy({ (0...5_256_000).contains($0) }) else { return nil }
        return Array(Set(ints)).sorted(by: >)
    }
}

struct NestAgendaEvent: Identifiable {
    var id: String
    var sourceID: UUID?
    var module: NestModule?
    var title: String
    var note: String = ""
    var day: String
    var clock: String = "09:00"
    var recurrence: NestRecurrence = .none
    var offsets: [Int] = [0]
    var until: String? = nil
    var projected: Bool = false
    var catchUp: Bool = false

    func days(from: Date, through: Date, calendar c: Calendar = NestCivilTime.calendar()) -> [Date] {
        guard let anchor = NestCivilTime.day(day, in: c) else { return [] }
        let from = max(anchor, c.startOfDay(for: from))
        let through = min(c.startOfDay(for: through), until.flatMap { NestCivilTime.day($0, in: c) } ?? .distantFuture)
        guard from <= through else { return [] }
        let component: Calendar.Component
        switch recurrence {
        case .none: return (from...through).contains(anchor) ? [anchor] : []
        case .daily: component = .day
        case .weekly: component = .weekOfYear
        case .monthly: component = .month
        case .yearly: component = .year
        }
        var index = max(0, (c.dateComponents([component], from: anchor, to: from).value(for: component) ?? 0) - 1)
        var days: [Date] = []
        while let candidate = c.date(byAdding: component, value: index, to: anchor), candidate <= through {
            if candidate >= from { days.append(candidate) }
            index += 1
        }
        return days
    }
}

enum NestAgenda {
    static func events(from records: [NestRecord]) -> [NestAgendaEvent] {
        let titleByID = Dictionary(records.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let byParent = Dictionary(grouping: records.filter { $0.fields["parentID"] != nil }, by: { $0.fields["parentID"] ?? "" })
        let overrides = Dictionary(records.filter { $0.module == .calendar && $0.fields["kind"] == "sourceOverride" }
            .compactMap { record in record.fields["sourceID"].map { ($0, record) } }, uniquingKeysWith: { first, _ in first })
        return records.flatMap { record -> [NestAgendaEvent] in
            let f = record.fields
            let kind = f["kind"] ?? "record"
            if record.module == .calendar {
                guard kind != "sourceOverride", let day = f["eventDate"] else { return [] }
                return [NestAgendaEvent(id: record.id.uuidString, sourceID: f["linkedID"].flatMap(UUID.init(uuidString:)),
                    module: f["categoryModule"].flatMap(NestModule.init(rawValue:)), title: record.title,
                    note: record.notes, day: day, clock: f["eventTime"] ?? "09:00",
                    recurrence: f["recurrence"].flatMap(NestRecurrence.init(rawValue:)) ?? .none,
                    offsets: f["offsets"].flatMap(NestCivilTime.offsets) ?? [0], until: f["endsOn"])]
            }
            guard f["active"] != "false", f["reminderEnabled"] != "false", f["finance.inactive"] != "true" else { return [] }
            let parent = f["parentID"].flatMap(UUID.init(uuidString:)).flatMap { titleByID[$0] }
            let title = [parent, record.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            func event(_ key: String, _ date: String?, clock: String = "09:00", offsets: [Int]? = nil,
                       recurrence: NestRecurrence = .none, until: String? = nil) -> NestAgendaEvent? {
                guard let date, NestCivilTime.day(date) != nil else { return nil }
                let id = record.id.uuidString + "|" + key
                let o = overrides[id]?.fields
                let lead = min(3_650, max(0, (f["reminderDays"] ?? f["finance.remind_days"]).flatMap(Int.init) ?? (record.module == .documents ? 7 : 0)))
                return NestAgendaEvent(id: id, sourceID: record.id, module: record.module,
                    title: title, day: date, clock: o?["eventTime"] ?? clock,
                    recurrence: recurrence, offsets: o?["offsets"].flatMap(NestCivilTime.offsets) ?? (offsets ?? Array(Set([lead * 1440, 0])).sorted(by: >)), until: until, projected: true)
            }
            var projected: [NestAgendaEvent] = []
            if record.module == .medicine, let times = f["times"], let firstDay = f["startDate"] {
                for clock in Set(times.split(separator: ",").prefix(12).map { $0.trimmingCharacters(in: .whitespaces) }) {
                    if let occurrence = event("dose:" + clock, firstDay, clock: clock, offsets: [0], recurrence: .daily, until: f["endDate"]) {
                        projected.append(occurrence)
                    }
                }
            }
            let possible: [(String, String?)]
            switch record.module {
            case .belongings: possible = [("warranty", kind == "warranty" ? f["endsOn"] : f["warrantyDate"])]
            case .transport: possible = [("service", f["dueDate"]), ("insurance", f["insuranceExpiry"] ?? f["insuranceDue"])]
            case .stock: possible = [("expiry", f["expires"])]
            case .maintenance: possible = [("service", f["dueDate"])]
            case .documents: possible = [("expiry", f["expires"])]
            case .medicine: possible = [("expiry", f["expires"])]
            case .subscriptions, .utilities: possible = [("payment", f["dueDate"] ?? f["finance.date"])]
            default: possible = [("reminder", f["reminderDate"])]
            }
            projected += possible.compactMap { event($0.0, $0.1) }
            if kind == "petRecord", let pet = event("pet", f["nextDate"].flatMap { $0.isEmpty ? nil : $0 } ?? f["date"],
                recurrence: f["repeat"].flatMap(NestRecurrence.init(rawValue:)) ?? .none) {
                projected.append(pet)
            }
            if kind == "vehiclePlan", let parentKey = f["parentID"], let threshold = f["dueKm"].flatMap(Int.init),
               let crossed = byParent[parentKey]?.filter({
                   $0.fields["kind"] == "vehicleLog" && ($0.fields["km"].flatMap(Int.init) ?? -1) >= threshold
               }).compactMap({ $0.fields["date"] }).min(),
               var mileage = event("mileage:" + String(threshold), crossed, offsets: [0]) {
                mileage.catchUp = true
                projected.append(mileage)
            }
            return projected
        }
    }

    static func agenda(_ events: [NestAgendaEvent], on date: Date, in c: Calendar = NestCivilTime.calendar()) -> [NestAgendaEvent] {
        events.filter { !$0.days(from: date, through: date, calendar: c).isEmpty }
            .sorted { ($0.clock, $0.title, $0.id) < ($1.clock, $1.title, $1.id) }
    }
}

struct NestReminder: Equatable, Sendable {
    let id: String
    let at: Date
    var once: Bool = false
    var lowStock: Bool = false

    static func build(from records: [NestRecord], now: Date = Date(), calendar: Calendar = NestCivilTime.calendar()) -> [NestReminder] {
        let horizon = calendar.date(byAdding: .year, value: 1, to: now) ?? now
        let events = NestAgenda.events(from: records)
        let upcoming: [NestReminder] = events.filter { !$0.catchUp }.flatMap { event in
            event.offsets.flatMap { offset in
                let seconds = TimeInterval(offset) * 60
                return event.days(from: now.addingTimeInterval(seconds), through: horizon.addingTimeInterval(seconds), calendar: calendar)
                    .compactMap { day -> NestReminder? in
                        guard let time = NestCivilTime.combine(day, clock: event.clock, calendar: calendar) else { return nil }
                        let trigger = time.addingTimeInterval(-seconds)
                        guard trigger > now, trigger <= horizon else { return nil }
                        return NestReminder(id: event.id + "|" + NestCivilTime.key(day, in: calendar) + "|" + String(offset), at: trigger)
                    }
            }
        }
        let mileage = events.filter(\.catchUp).flatMap { event -> [NestReminder] in
            guard let day = NestCivilTime.day(event.day, in: calendar),
                  let time = NestCivilTime.combine(day, clock: event.clock, calendar: calendar) else { return [] }
            return event.offsets.map { offset in
                let planned = time.addingTimeInterval(-TimeInterval(offset) * 60)
                return NestReminder(id: event.id + "|" + String(offset), at: max(planned, now.addingTimeInterval(5)), once: true)
            }
        }
        let stock = records.filter { $0.module == .stock }
        let batches = Dictionary(grouping: stock.filter { $0.fields["kind"] == "stockBatch" },
                                 by: { $0.fields["parentID"] ?? "" })
        let lowStock: [NestReminder] = stock.compactMap { product in
            guard (product.fields["kind"] ?? "record") == "record",
                  let minimum = product.fields["minimum"].flatMap({ Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }),
                  minimum > 0 else { return nil }
            let total = batches[product.id.uuidString, default: []].reduce(Decimal(0)) { sum, batch in
                sum + (batch.fields["quantity"].flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) } ?? 0)
            }
            guard total < minimum else { return nil }
            return NestReminder(id: product.id.uuidString + "|low-stock", at: now.addingTimeInterval(5), once: true, lowStock: true)
        }
        return mileage + lowStock + Array(upcoming.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.prefix(60))

    }
}
