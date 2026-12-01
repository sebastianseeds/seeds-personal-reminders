import Foundation

/// Resolves the user's primary list and the outstanding-task count shown in badges.
public enum PrimaryList {
    public static let defaultsKey = "primaryListID"

    /// The chosen list if it still exists, otherwise the first list, otherwise nil.
    public static func resolve(_ id: UUID?, in db: Database) -> TaskList? {
        if let id, let l = db.list(id) { return l }
        return db.lists.first
    }

    public static func count(in db: Database, primaryID: UUID?, now: Date, calendar: Calendar) -> Int {
        guard let l = resolve(primaryID, in: db) else { return 0 }
        return DesktopPanelLogic.tasks(in: db, listID: l.id, now: now, calendar: calendar).count
    }

    public static func label(_ count: Int) -> String { count >= 1000 ? "999+" : String(count) }
}
