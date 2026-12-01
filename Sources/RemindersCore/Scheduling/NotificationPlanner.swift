import Foundation

/// A notification request described independently of UserNotifications, so planning is unit-testable.
public struct PlannedNotification: Equatable, Sendable {
    public static let idPrefix = "reminders."
    public var id: String
    public var title: String
    public var body: String
    public var components: DateComponents
    public var repeats: Bool
}

/// Turns the database into the complete set of notifications that should be pending.
/// The scheduler removes all pending requests with `idPrefix` and re-adds this set, which makes
/// completing, editing and deleting tasks cancel/reschedule correctly.
///
/// Design notes
/// - Recurring tasks: only the next occurrence is scheduled (no nudges, no backlog).
/// - One-time tasks with a nudge: if still in the future, the due notification plus a bounded number
///   of follow-ups are scheduled as one-shots; once overdue, an OS-level repeating trigger takes over.
/// - Weekly reviews: OS-level weekly repeating trigger (works while the app is closed).
public enum NotificationPlanner {
    public static let maxRequests = 60
    public static let dailyFollowUps = 14
    public static let weeklyFollowUps = 8

    public static func plan(_ db: Database, now: Date, calendar: Calendar) -> [PlannedNotification] {
        var repeating: [PlannedNotification] = []
        var once: [(Date, PlannedNotification)] = []
        let unit: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]

        for t in db.tasks where !t.isCompleted {
            guard let n = t.notification, let due = t.due else { continue }
            let fire = t.dueHasTime ? due : (calendar.date(bySettingHour: n.hour, minute: n.minute, second: 0, of: due) ?? due)
            let listName = db.list(t.listID)?.name ?? ""
            let body = listName.isEmpty ? "Due" : "\(listName) · due"
            func make(_ id: String, at d: Date) -> (Date, PlannedNotification) {
                (d, PlannedNotification(id: PlannedNotification.idPrefix + "task.\(t.id.uuidString).\(id)", title: t.title,
                                        body: body, components: calendar.dateComponents(unit, from: d), repeats: false))
            }
            if fire > now { once.append(make("due", at: fire)) }
            guard t.recurrence == nil, n.nudge != .none else { continue }
            if fire > now {
                let (step, count): (Calendar.Component, Int) = n.nudge == .daily ? (.day, dailyFollowUps) : (.weekOfYear, weeklyFollowUps)
                for k in 1...count {
                    if let d = calendar.date(byAdding: step, value: k, to: fire) { once.append(make("nudge\(k)", at: d)) }
                }
            } else {
                var c = calendar.dateComponents([.hour, .minute], from: fire)
                if n.nudge == .weekly { c.weekday = calendar.component(.weekday, from: fire) }
                repeating.append(PlannedNotification(id: PlannedNotification.idPrefix + "task.\(t.id.uuidString).repeat",
                                                     title: t.title, body: body + " (still outstanding)", components: c, repeats: true))
            }
        }

        for r in db.reviews where r.isEnabled {
            guard let list = db.list(r.listID) else { continue }
            let c = DateComponents(hour: r.hour, minute: r.minute, weekday: r.weekday)
            repeating.append(PlannedNotification(id: PlannedNotification.idPrefix + "review.\(r.id.uuidString)",
                                                 title: "Weekly review: \(list.name)",
                                                 body: "Review your outstanding tasks in \(list.name).", components: c, repeats: true))
        }

        let sortedOnce = once.filter { $0.0 > now }.sorted { $0.0 < $1.0 }.map(\.1)
        return Array((repeating + sortedOnce).prefix(maxRequests))
    }
}
