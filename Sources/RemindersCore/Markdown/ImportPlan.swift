import Foundation

public enum ImportTarget: Equatable, Sendable {
    /// One list per `#` heading (merging into an existing list with the same name).
    /// Content without a heading goes to `defaultListName`.
    case byHeading(defaultListName: String)
    /// Everything goes into this list, regardless of headings.
    case existingList(UUID)
}

public struct ImportSummary: Equatable, Sendable {
    public var listsCreated = 0
    public var categoriesCreated = 0
    public var tasksAdded = 0
    public var duplicatesSkipped = 0
    public var affectedListIDs: [UUID] = []
}

/// A reviewable description of what an import would do. Building a plan never touches the database;
/// `applying` returns a modified *copy* so a failed or cancelled import cannot corrupt existing data.
public struct ImportPlan: Equatable, Sendable {
    public struct PlannedTask: Equatable, Sendable { public var parsed: ParsedTask; public var isDuplicate: Bool }
    public struct PlannedCategory: Equatable, Sendable {
        public var name: String?; public var isExisting: Bool; public var tasks: [PlannedTask]
    }
    public struct PlannedList: Equatable, Sendable {
        public var name: String; public var existingID: UUID?; public var categories: [PlannedCategory]
    }

    public var lists: [PlannedList]
    public var diagnostics: [Diagnostic]
    public var target: ImportTarget

    public var taskCount: Int { lists.flatMap(\.categories).reduce(0) { $0 + $1.tasks.count } }
    public var duplicateCount: Int { lists.flatMap(\.categories).flatMap(\.tasks).filter(\.isDuplicate).count }
    public var isEmpty: Bool { lists.isEmpty }

    /// Normalization used for duplicate detection: case/diacritic/whitespace/edge-punctuation insensitive.
    public static func normalizedKey(_ title: String) -> String {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let collapsed = folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }

    public static func make(document: ParsedDocument, target: ImportTarget, database: Database) -> ImportPlan {
        var planned: [PlannedList] = []
        var diags = document.diagnostics
        for pl in document.lists {
            let hasContent = pl.categories.contains { $0.name != nil || !$0.tasks.isEmpty }
            guard hasContent else {
                if let name = pl.name { diags.append(Diagnostic(line: 0, severity: .info, message: "List '\(name)' is empty.")) }
                continue
            }
            let existing = resolveList(named: pl.name, target: target, in: database, alsoPlanned: planned)
            let displayName: String
            if case .existingList(let id) = target { displayName = database.list(id)?.name ?? "List" }
            else if case .byHeading(let def) = target { displayName = pl.name ?? def } else { displayName = "List" }
            var existingKeys = Set<String>()
            if let ex = existing { for t in database.tasks where t.listID == ex.id { existingKeys.insert(normalizedKey(t.title)) } }
            let existingCats = existing.map { database.categories(in: $0.id) } ?? []
            let cats = pl.categories.map { pc in
                PlannedCategory(
                    name: pc.name,
                    isExisting: pc.name.map { n in existingCats.contains { $0.name.caseInsensitiveCompare(n) == .orderedSame } } ?? false,
                    tasks: pc.tasks.map { PlannedTask(parsed: $0, isDuplicate: existingKeys.contains(normalizedKey($0.title))) })
            }
            // Merge consecutive same-named plan entries for the same target list so the preview mirrors the result.
            if let idx = planned.firstIndex(where: { $0.name.caseInsensitiveCompare(displayName) == .orderedSame && $0.existingID == existing?.id }) {
                planned[idx].categories += cats
            } else {
                planned.append(PlannedList(name: displayName, existingID: existing?.id, categories: cats))
            }
        }
        if document.lists.isEmpty {
            diags.append(Diagnostic(line: 0, severity: .warning, message: "No tasks or headings were found in this Markdown."))
        }
        return ImportPlan(lists: planned, diagnostics: diags, target: target)
    }

    private static func resolveList(named name: String?, target: ImportTarget, in db: Database,
                                    alsoPlanned: [PlannedList]) -> TaskList? {
        switch target {
        case .existingList(let id): return db.list(id)
        case .byHeading(let def):
            let n = name ?? def
            return db.lists.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }
        }
    }

    /// `defaultReminder` is applied to outstanding, non-recurring tasks that have no `notify:` metadata;
    /// tasks without a due date get today as their due date so the reminder can fire.
    public func applying(to database: Database, skipDuplicates: Bool = true, defaultReminder: NotificationSchedule? = nil,
                         now: Date = Date(), calendar: Calendar = .current) -> (database: Database, summary: ImportSummary) {
        var db = database
        var summary = ImportSummary()
        for pl in lists {
            var listID: UUID
            if let id = pl.existingID, db.list(id) != nil { listID = id }
            else if let match = db.lists.first(where: { $0.name.caseInsensitiveCompare(pl.name) == .orderedSame }),
                    case .byHeading = target { listID = match.id }
            else {
                let l = TaskList(name: pl.name, createdAt: now)
                db.lists.append(l); listID = l.id; summary.listsCreated += 1
            }
            if !summary.affectedListIDs.contains(listID) { summary.affectedListIDs.append(listID) }
            for pc in pl.categories {
                var catID: UUID?
                if let name = pc.name {
                    if let c = db.categories(in: listID).first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { catID = c.id }
                    else {
                        let c = TaskCategory(listID: listID, name: name)
                        db.categories.append(c); catID = c.id; summary.categoriesCreated += 1
                    }
                }
                for pt in pc.tasks {
                    if pt.isDuplicate && skipDuplicates { summary.duplicatesSkipped += 1; continue }
                    let p = pt.parsed
                    var due = p.due, hasTime = p.dueHasTime
                    if let r = p.recurrence, due == nil, !p.isCompleted {
                        due = RecurrenceEngine.firstDue(rule: r, now: now, calendar: calendar); hasTime = false
                    }
                    var notification = p.notification
                    if notification == nil, let d = defaultReminder, !p.isCompleted, p.recurrence == nil {
                        notification = d
                        if due == nil { due = calendar.startOfDay(for: now); hasTime = false }
                    }
                    let completedAt = p.isCompleted ? (p.completedAt ?? now) : nil
                    let task = TaskItem(listID: listID, categoryID: catID, title: p.title, notes: p.notes,
                                        isCompleted: p.isCompleted, completedAt: completedAt, due: due,
                                        dueHasTime: hasTime, priority: p.priority, recurrence: p.recurrence,
                                        notification: notification, createdAt: now)
                    db.tasks.append(task)
                    if let c = completedAt {
                        db.completions.append(CompletionRecord(taskID: task.id, listID: listID, taskTitle: task.title,
                                                               completedAt: c, dueDate: due))
                    }
                    summary.tasksAdded += 1
                }
            }
        }
        return (db, summary)
    }
}
