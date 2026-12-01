import Foundation

/// Decides what the floating desktop panel shows and whether it is visible.
public enum DesktopPanelLogic {
    /// Outstanding tasks (optionally for one list): dated tasks first by due date, then undated ones in list order.
    /// A recurring task only appears once it is due (today or overdue); after completion it disappears until then.
    public static func tasks(in db: Database, listID: UUID?, now: Date, calendar: Calendar) -> [TaskItem] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let open = db.tasks.filter { t in
            guard !t.isCompleted, listID == nil || t.listID == listID else { return false }
            if t.recurrence != nil, let due = t.due { return due < tomorrow }
            return true
        }
        let dated = open.filter { $0.due != nil }.sorted { $0.due! < $1.due! }
        return dated + open.filter { $0.due == nil }
    }

    /// The widget stays visible when empty (it shows "All done").
    public static func shouldShow(enabled: Bool, tasks: [TaskItem]) -> Bool { enabled }
}
