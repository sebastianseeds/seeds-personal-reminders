import Foundation

/// Writes lists in the same syntax `MarkdownParser` reads.
public struct MarkdownExporter: Sendable {
    public var calendar: Calendar
    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func export(lists: [TaskList], in db: Database, includeCompleted: Bool = true) -> String {
        lists.map { export(list: $0, in: db, includeCompleted: includeCompleted) }.joined(separator: "\n")
    }

    public func export(list: TaskList, in db: Database, includeCompleted: Bool = true) -> String {
        var out = ["# \(list.name)", ""]
        func emit(_ tasks: [TaskItem]) {
            for t in tasks where includeCompleted || !t.isCompleted { out.append(contentsOf: lines(for: t)) }
        }
        emit(db.tasks(in: list.id, category: nil))
        if out.last != "" { out.append("") }
        for cat in db.categories(in: list.id) {
            out.append("## \(cat.name)")
            emit(db.tasks(in: list.id, category: cat.id))
            out.append("")
        }
        while out.count > 1, out.last == "", out[out.count - 2] == "" { out.removeLast() }
        return out.joined(separator: "\n") + "\n"
    }

    func lines(for t: TaskItem) -> [String] {
        let dates = MarkdownDates(calendar: calendar)
        var l = ["- [\(t.isCompleted ? "x" : " ")] \(t.title)"]
        if let d = t.due { l.append("  - due: \(dates.format(d, hasTime: t.dueHasTime))") }
        if let r = t.recurrence { l.append("  - repeat: \(r.markdown)") }
        if t.priority != .none { l.append("  - priority: \(t.priority.label.lowercased())") }
        if let n = t.notification { l.append("  - notify: \(n.markdown)") }
        if t.isCompleted, let c = t.completedAt { l.append("  - done: \(dates.format(c, hasTime: true))") }
        let noteLines = t.notes.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = noteLines.first {
            l.append("  - notes: \(first)")
            for extra in noteLines.dropFirst() { l.append("    \(extra)") }
        }
        return l
    }
}
