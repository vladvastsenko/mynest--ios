import Foundation
import UserNotifications

/// iOS owns notifications between launches; no background process or Watch app needed.
actor NestReminderScheduler {
    static let shared = NestReminderScheduler()
    private static let prefix = "mynest.local."
    private let center: UNUserNotificationCenter
    private let presenter = NestNotificationPresenter()
    private var running = false
    private var pendingWork: ([NestReminder], String, String?)?
    private let seenKey = "mynest.reminder.thresholds.v1"

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Calls coalesce while UserNotifications is waiting on the system service, so an
    /// earlier settings snapshot cannot reinsert alerts after a later deletion or restore.
    func reconcile(_ candidates: [NestReminder], message: String, stockMessage: String? = nil) async {
        if center.delegate == nil { center.delegate = presenter }
        pendingWork = (candidates, message, stockMessage)
        guard !running else { return }
        running = true
        defer { running = false }
        while let (desired, message, stockMessage) = pendingWork {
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
            let previousSeen = Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? [])
            let conditions = Set(desired.filter(\.once).map { Self.prefix + $0.id })
            var seen = previousSeen.intersection(conditions)
            let preserved = Set(existing.map(\.identifier)).intersection(seen)
            let scheduled = desired.filter { !seen.contains(Self.prefix + $0.id) }
                .sorted { ($0.at, $0.id) < ($1.at, $1.id) }.prefix(max(0, 60 - preserved.count))
            let wanted = Set(scheduled.map { Self.prefix + $0.id }).union(preserved)
            let removed = previous.keys.filter { !wanted.contains($0) }
            center.removePendingNotificationRequests(withIdentifiers: removed)
            center.removeDeliveredNotifications(withIdentifiers: Array(Set(removed).union(previousSeen.subtracting(seen))))
            UserDefaults.standard.set(Array(seen).sorted(), forKey: seenKey)
            for alert in scheduled where alert.at > Date() {
                if pendingWork != nil { break }
                let id = Self.prefix + alert.id
                let body = alert.lowStock ? (stockMessage ?? message) : message
                if let before = previous[id], before.content.body == body,
                    let date = (before.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                    abs(date.timeIntervalSince(alert.at)) < 1 { continue }
                let content = UNMutableNotificationContent()
                content.title = "MyNest"
                content.body = body
                content.sound = .default
                // The lock-screen/Watch payload never contains actual record names or medicine.
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
                var components = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: alert.at)
                components.timeZone = utc.timeZone
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                do {
                    try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                    // Future conditions must still be reschedulable if user edits the event.
                    if alert.once && alert.at.timeIntervalSinceNow < 15 {
                        seen.insert(id)
                        UserDefaults.standard.set(Array(seen).sorted(), forKey: seenKey)
                    }
                }
                catch { /* Reconcile again at the next foreground or record change. */ }
            }
        }
    }
}


private final class NestNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
