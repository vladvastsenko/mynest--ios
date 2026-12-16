import Foundation

struct HouseholdField: Identifiable {
    enum Control { case text, number, date, toggle, options([String]), link(NestModule) }
    let id: String
    let label: String
    let control: Control
    let required: Bool

    init(_ id: String, _ label: String, _ control: Control = .text, required: Bool = false) {
        self.id = id
        self.label = label
        self.control = control
        self.required = required
    }
}

enum HouseholdSchema {
    static func title(_ module: NestModule) -> String {
        switch module {
        case .belongings: "My things"
        case .transport: "Transport"
        case .stock: "Stock"
        case .maintenance: "Home maintenance"
        case .medicine: "Medicine cabinet"
        case .pets: "Pets"
        default: "Records"
        }
    }

    static func fields(_ row: NestRecord) -> [HouseholdField] {
        switch row.householdKind {
        case "warranty":
            return [.init("months", "Warranty months", .number), .init("endsOn", "Warranty ends", .date),
                    .init("reminderDays", "Days before reminder", .number)]
        case "vehicleLog":
            return [.init("type", "Log type", .options(HouseholdRules.vehicleKinds), required: true),
                    .init("date", "Date", .date, required: true), .init("km", "Odometer (km)", .number),
                    .init("quantity", "Fuel (L) or charge (kWh)", .number), .init("full", "Full tank or charge", .toggle),
                    .init("documentID", "Linked document", .link(.documents))]
        case "vehiclePlan":
            return [.init("type", "Task type", .options(HouseholdRules.vehicleKinds.filter { !["mileage", "fuel", "charge"].contains($0) }), required: true),
                    .init("dueDate", "Due date", .date), .init("dueKm", "Due at odometer (km)", .number),
                    .init("repeatMonths", "Repeat every (months)", .number), .init("repeatKm", "Repeat every (km)", .number),
                    .init("reminderDays", "Days before reminder", .number)]
        case "stockBatch":
            return [.init("received", "Received", .date, required: true), .init("expires", "Expires", .date),
                    .init("quantity", "Quantity", .number, required: true), .init("reminderDays", "Days before reminder", .number)]
        case "stockConsume":
            return [.init("date", "Date", .date, required: true), .init("quantity", "Quantity", .number, required: true)]
        case "careMaterial":
            return [.init("productID", "Stock product", .link(.stock), required: true),
                    .init("quantity", "Quantity", .number, required: true)]
        case "careLog":
            return [.init("date", "Completed on", .date, required: true),
                    .init("documentID", "Linked document", .link(.documents))]
        case "petRecord":
            return [.init("type", "Record type", .options(HouseholdRules.petKinds), required: true),
                    .init("date", "Date", .date, required: true), .init("nextDate", "Next date", .date),
                    .init("repeat", "Repeat", .options(HouseholdRules.petRepeats), required: true),
                    .init("reminderDays", "Days before reminder", .number)]
        default: break
        }
        switch row.module {
        case .belongings:
            return [.init("category", "Category"), .init("manufacturer", "Manufacturer"), .init("model", "Model"),
                    .init("serialNumber", "Serial number"), .init("purchased", "Purchase date", .date),
                    .init("shop", "Shop"), .init("location", "Location")]
        case .transport:
            return [.init("type", "Vehicle type", .options(HouseholdRules.vehicleTypes), required: true), .init("manufacturer", "Make"),
                    .init("model", "Model"), .init("year", "Year", .number), .init("vin", "VIN"), .init("registration", "Registration")]
        case .stock:
            return [.init("category", "Category"), .init("location", "Location"),
                    .init("unit", "Unit", required: true), .init("minimum", "Minimum quantity", .number),
                    .init("barcode", "Barcode")]
        case .maintenance:
            return [.init("category", "Category"), .init("location", "Location"), .init("assetID", "Linked item", .link(.belongings)),
                    .init("dueDate", "Due date", .date, required: true), .init("repeatDays", "Repeat every (days)", .number),
                    .init("repeatMonths", "Repeat every (months)", .number),
                    .init("reminderDays", "Days before reminder", .number), .init("active", "Active", .toggle)]
        case .medicine:
            return [.init("category", "Category"), .init("quantity", "Quantity"), .init("expires", "Expires", .date),
                    .init("reminderDays", "Days before reminder", .number), .init("person", "Person"), .init("dose", "Dose"),
                    .init("startDate", "Schedule starts", .date), .init("endDate", "Schedule ends", .date),
                    .init("times", "Dose times (HH:mm, separated by commas)"), .init("active", "Active", .toggle)]
        case .pets:
            return [.init("species", "Species", required: true), .init("birthday", "Birth date", .date)]
        default: return []
        }
    }

    static func newRoot(_ module: NestModule) -> NestRecord {
        var row = NestRecord(module: module, title: "")
        switch module {
        case .transport: row.fields["type"] = "car"
        case .stock: row.fields["minimum"] = "0"
        case .maintenance: row.fields.merge(["dueDate": HouseholdRules.today, "active": "true", "reminderDays": "7"]) { _, rhs in rhs }
        case .medicine: row.fields.merge(["active": "true", "reminderDays": "30"]) { _, rhs in rhs }
        default: break
        }
        return row
    }

    static func newChild(_ kind: String, _ parent: NestRecord) -> NestRecord {
        var row = HouseholdRules.child(kind, of: parent)
        switch kind {
        case "warranty": row.fields["reminderDays"] = "30"
        case "vehicleLog": row.fields.merge(["date": HouseholdRules.today, "type": "service"]) { _, rhs in rhs }
        case "vehiclePlan": row.fields.merge(["type": "service", "reminderDays": "7"]) { _, rhs in rhs }
        case "stockBatch": row.fields.merge(["received": HouseholdRules.today, "reminderDays": "3"]) { _, rhs in rhs }
        case "stockConsume", "careLog": row.fields["date"] = HouseholdRules.today
        case "petRecord": row.fields.merge(["date": HouseholdRules.today, "type": "vaccine", "repeat": "none", "reminderDays": "1"]) { _, rhs in rhs }
        default: break
        }
        return row
    }

    static func hasCosts(_ row: NestRecord) -> Bool {
        !["stockMovement", "stockConsume", "stockBatch", "careMaterial", "vehiclePlan", "warranty"].contains(row.householdKind)
    }

    static func validate(_ row: NestRecord, siblings: [NestRecord]) throws {
        if row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HouseholdRules.Problem.title }
        for f in fields(row) {
            let value = row.h(f.id)
            if value.isEmpty {
                if f.required { throw HouseholdRules.Problem.details }
                continue
            }
            switch f.control {
            case .date:
                guard HouseholdRules.date(value) != nil else { throw HouseholdRules.Problem.date }
            case .number:
                _ = try HouseholdRules.quantity(value)
            case let .options(allowed):
                guard allowed.contains(value) else { throw HouseholdRules.Problem.details }
            default: break
            }
        }
        func int(_ key: String, _ range: ClosedRange<Int>) throws {
            let value = row.h(key)
            if value.isEmpty { return }
            guard let n = Int(value), range.contains(n) else { throw HouseholdRules.Problem.details }
        }
        try int("repeatDays", 1...36500); try int("repeatMonths", 1...1200); try int("repeatKm", 1...100_000_000)
        try int("dueKm", 0...100_000_000); try int("months", 1...1200)
        try int("year", 1800...2200); try int("reminderDays", 0...(row.module == .medicine ? 365 : 3650))
        guard row.h("repeatDays").isEmpty || row.h("repeatMonths").isEmpty else { throw HouseholdRules.Problem.details }
        guard row.h("birthday").isEmpty || row.h("birthday") <= HouseholdRules.today else { throw HouseholdRules.Problem.date }
        switch row.householdKind {
        case "vehicleLog":
            guard row.h("date") <= HouseholdRules.today else { throw HouseholdRules.Problem.date }
            guard HouseholdRules.checkOdometer(row, siblings) else { throw HouseholdRules.Problem.odometer }
            if ["fuel", "charge"].contains(row.h("type")), !row.h("quantity").isEmpty {
                _ = try HouseholdRules.quantity(row.h("quantity"), positive: true)
            }
        case "vehiclePlan":
            guard !row.h("dueDate").isEmpty || !row.h("dueKm").isEmpty else { throw HouseholdRules.Problem.details }
        case "stockBatch":
            _ = try HouseholdRules.quantity(row.h("quantity"), positive: true)
            guard row.h("expires").isEmpty || row.h("expires") >= row.h("received") else { throw HouseholdRules.Problem.date }
        case "stockConsume", "careMaterial":
            _ = try HouseholdRules.quantity(row.h("quantity"), positive: true)
        case "careLog":
            guard row.h("date") <= HouseholdRules.today else { throw HouseholdRules.Problem.date }
        case "petRecord":
            guard row.h("nextDate").isEmpty || row.h("nextDate") >= row.h("date"), row.h("repeat") == "none" || !row.h("nextDate").isEmpty else { throw HouseholdRules.Problem.date }
        default:
            if row.module == .stock {
                let barcode = row.h("barcode")
                guard barcode.count <= 128, barcode.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { throw HouseholdRules.Problem.details }
                if !barcode.isEmpty, siblings.contains(where: { $0.id != row.id && $0.householdKind == "record" && $0.h("barcode") == barcode }) {
                    throw HouseholdRules.Problem.barcode
                }
                if let old = siblings.first(where: { $0.id == row.id }), old.h("unit") != row.h("unit"),
                   HouseholdRules.children(of: row, siblings).contains(where: { $0.householdKind == "stockBatch" }) { throw HouseholdRules.Problem.units }
            }
            if row.module == .medicine {
                let times = row.h("times").split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if !row.h("times").isEmpty {
                    guard times.count <= 12, times.allSatisfy({ $0.range(of: #"^([01][0-9]|2[0-3]):[0-5][0-9]$"#, options: .regularExpression) != nil }),
                          !row.h("startDate").isEmpty, row.h("endDate").isEmpty || row.h("endDate") >= row.h("startDate")
                    else { throw HouseholdRules.Problem.details }
                }
            }
        }
    }
}
