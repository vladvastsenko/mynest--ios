import Foundation

enum NestModule: String, Codable, Hashable, CaseIterable, Identifiable {
    case belongings, transport, stock, maintenance, pets, documents, shopping, expenses, income, calendar, subscriptions, utilities, medicine
    var id: String { rawValue }
    var key: String { "module." + rawValue }
    var asset: String? {
        switch self {
        case .belongings: "assets"
        case .stock: "supplies"
        case .maintenance: "care"
        case .calendar: nil
        default: rawValue
        }
    }

    static let homeOrder: [Self] = [.calendar, .belongings, .transport, .stock, .maintenance, .medicine, .documents, .shopping, .expenses, .income, .subscriptions, .utilities, .pets]
}

struct NestAttachment: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var filename: String
    var contentType: String
    var byteCount: Int64
    var storedName: String
}

struct NestRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var module: NestModule
    var title: String
    var notes = ""
    var fields: [String: String] = [:]
    var attachments: [NestAttachment] = []
    var createdAt = Date.now
    var updatedAt = Date.now
    var linkedExpenseID: UUID?
    var amount: Decimal?
    var currency: String?
    var addToExpenses = false
}

struct NestHousehold: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
}

struct NestSettings: Codable, Equatable {
    var language: String?
    var userName = ""
    var currency = "EUR"
    var country = Locale.current.region?.identifier ?? "FI"
    var units = "metric"
    var dashboard: [NestModule] = NestModule.homeOrder
    var hidden: Set<NestModule> = []
    var theme = "system"
    var appLock = false
}

enum NestDataError: LocalizedError {
    case invalidRecord, invalidFile, fileTooLarge, damagedBackup, futureVersion, limitExceeded, restoreDestinationChanged
    var errorDescription: String? {
        switch self {
        case .invalidRecord: String(localized: "error.invalidRecord")
        case .invalidFile: String(localized: "error.invalidFile")
        case .fileTooLarge: String(localized: "error.fileTooLarge")
        case .damagedBackup: String(localized: "error.damagedBackup")
        case .futureVersion: String(localized: "error.futureVersion")
        case .limitExceeded: String(localized: "error.limitExceeded")
        case .restoreDestinationChanged: String(localized: "error.restoreDestinationChanged")
        }
    }
}
