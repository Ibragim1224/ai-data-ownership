import Foundation
import Observation
import UserNotifications

/// An optional local reminder to come back once the export email arrives.
///
/// Local only: scheduled on this iPhone with `UNUserNotificationCenter`.
/// No push server, no network. Permission is asked only when the user taps
/// a reminder option. There is at most one reminder at a time.
@MainActor
@Observable
final class ExportReminder {
    enum State: Equatable {
        case none
        case scheduled(Date)
        /// The user said no to notifications (or turned them off in Settings).
        case denied
    }

    /// When to remind.
    enum Delay: String, CaseIterable, Identifiable {
        case thirtyMinutes = "In 30 minutes"
        case twoHours = "In 2 hours"
        case tomorrowMorning = "Tomorrow at 9 AM"
        var id: Self { self }

        func fireDate(from now: Date = .now, calendar: Calendar = .current) -> Date {
            switch self {
            case .thirtyMinutes: return now.addingTimeInterval(30 * 60)
            case .twoHours: return now.addingTimeInterval(2 * 60 * 60)
            case .tomorrowMorning:
                let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
                return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
            }
        }
    }

    static let identifier = "export-email-reminder"

    private(set) var state: State = .none

    /// Reads the current reminder (if any) from the system, e.g. at launch.
    func refresh() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        if let request = pending.first(where: { $0.identifier == Self.identifier }),
           let trigger = request.trigger as? UNCalendarNotificationTrigger,
           let date = trigger.nextTriggerDate() {
            state = .scheduled(date)
        } else if case .scheduled = state {
            state = .none
        }
    }

    /// Asks for permission (only the first time), then schedules the reminder.
    func schedule(_ delay: Delay) async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else {
            state = .denied
            return
        }

        let date = delay.fireDate()
        let content = UNMutableNotificationContent()
        content.title = "Check your email"
        content.body = "Your ChatGPT export email may have arrived — come back to import it."
        content.sound = .default

        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let request = UNNotificationRequest(
            identifier: Self.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
        // Same identifier: a new reminder replaces the old one.
        do {
            try await center.add(request)
            state = .scheduled(date)
        } catch {
            state = .none
        }
    }

    /// Removes the reminder, pending or already shown.
    func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
        state = .none
    }
}
