import Foundation
import Observation
import RemindersCore
@preconcurrency import UserNotifications

/// Bridges `NotificationPlanner` output to UNUserNotificationCenter.
/// Scheduling is delegated to macOS, so notifications fire while the app is closed.
@MainActor @Observable
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    var status: UNAuthorizationStatus = .notDetermined
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var inFlight: Task<Void, Never>?

    override init() {
        super.init()
        center.delegate = self
    }

    var isAuthorized: Bool { status == .authorized || status == .provisional }

    func refreshStatus() async {
        status = await center.notificationSettings().authorizationStatus
    }

    /// Asks for permission if it has not been decided yet. Returns whether notifications are allowed.
    @discardableResult
    func ensureAuthorization() async -> Bool {
        await refreshStatus()
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            await refreshStatus()
        }
        return isAuthorized
    }

    /// Debounced, serialized reconcile: pending requests are replaced with the planner's output.
    func scheduleReconcile(_ db: Database, calendar: Calendar = .current) {
        generation += 1
        let mine = generation
        let previous = inFlight
        inFlight = Task { [weak self] in
            await previous?.value
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, mine == self.generation else { return }
            await self.reconcile(db, calendar: calendar)
        }
    }

    private func reconcile(_ db: Database, calendar: Calendar) async {
        await refreshStatus()
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(PlannedNotification.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)
        guard isAuthorized else { return }
        for p in NotificationPlanner.plan(db, now: Date(), calendar: calendar) {
            let content = UNMutableNotificationContent()
            content.title = p.title; content.body = p.body; content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: p.components, repeats: p.repeats)
            try? await center.add(UNNotificationRequest(identifier: p.id, content: content, trigger: trigger))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}
