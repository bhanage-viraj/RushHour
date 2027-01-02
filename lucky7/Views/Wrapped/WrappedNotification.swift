// Views/Wrapped/WrappedNotification.swift
// One reminder, the morning after the banner first showed up, for people who haven't taken the ride yet.

import Foundation
import UserNotifications

enum WrappedNotification {
    static let id = "rushhour.wrapped2026"
    /// Set when the notification or the pop-up's button is tapped, until Wrapped opens. Saved, because the tap can be what starts the app.
    static let tappedKey = "wrapped2026NotificationTapped"
    private static let scheduledKey = "wrapped2026NotificationScheduled"

    /// Only ever scheduled once. Without permission nothing is saved, so it's tried again next time.
    static func schedule() async {
        let defaults = UserDefaults.standard, center = UNUserNotificationCenter.current()
        guard !defaults.bool(forKey: WrappedStoryScreen.seenKey), !defaults.bool(forKey: scheduledKey),
              await center.notificationSettings().authorizationStatus == .authorized else { return }

        let content = UNMutableNotificationContent()
        content.title = "Your \(YearWrapped.year) Wrapped is ready"
        content.body = "Tap to unlock it and take the ride"
        content.sound = .default

        let calendar = Calendar.current, tomorrow = calendar.date(byAdding: .day, value: 1, to: .now)!
        let morning = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow)!
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: morning.timeIntervalSinceNow, repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            defaults.set(true, forKey: scheduledKey)
        } catch {
            print("WrappedNotification: \(error)")
        }
    }

    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
}
