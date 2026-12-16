import Foundation
import UserNotifications

/// iOS owns notifications between launches; no background process or Watch app needed.
actor NestReminderScheduler {
    static let shared = NestReminderScheduler()
    private static let prefix = "mynest.local."
    private let center: UNUserNotificationCenter
    private var running = false
    private var pendingWork: ([NestReminder], String)?

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Calls coalesce while UserNotifications is waiting on the system service, so an
    /// earlier settings snapshot cannot reinsert alerts after a later deletion or restore.
    func reconcile(_ candidates: [NestReminder], message: String) async {
        pendingWork = (candidates, message)
        guard !running else { return }
        running = true
        defer { running = false }
        while let (desired, message) = pendingWork {
            pendingWork = nil
            let settings = await center.notificationSettings()
            let existing = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(Self.prefix) }
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional ||
                    settings.authorizationStatus == .ephemeral else {
                center.removePendingNotificationRequests(withIdentifiers: existing.map(\.identifier))
                continue
            }
            guard pendingWork == nil else { continue }
            let previous = Dictionary(existing.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
            let current = Dictionary(desired.map { (Self.prefix + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let removed = previous.keys.filter { current[$0] == nil }
            center.removePendingNotificationRequests(withIdentifiers: removed)
            center.removeDeliveredNotifications(withIdentifiers: removed)
            for alert in desired where alert.at > Date() {
                if pendingWork != nil { break }
                let id = Self.prefix + alert.id
                if let before = previous[id], before.content.body == message,
                    let date = (before.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                    abs(date.timeIntervalSince(alert.at)) < 1 { continue }
                let content = UNMutableNotificationContent()
                content.title = "MyNest"
                content.body = message
                content.sound = .default
                // The lock-screen/Watch payload never contains actual record names or medicine.
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
                var components = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: alert.at)
                components.timeZone = utc.timeZone
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) }
                catch { /* Reconcile again at the next foreground or record change. */ }
            }
        }
    }
}

