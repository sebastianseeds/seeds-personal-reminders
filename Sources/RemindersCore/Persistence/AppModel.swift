import Foundation
import Observation

/// Single source of truth for the UI. All mutations go through `mutate`, which
/// - records an undo snapshot (the database is small, so snapshots are simple and reliable),
/// - schedules a debounced atomic save,
/// - notifies `onChange` so notifications can be reconciled.
@MainActor @Observable
public final class AppModel {
    public private(set) var db: Database
    public var lastError: String?
    /// Message about recovery performed at startup (e.g. restored from backup).
    public var startupNotice: String?

    @ObservationIgnored public var undoManager = UndoManager()
    @ObservationIgnored public var onChange: ((Database) -> Void)?
    @ObservationIgnored public var calendar: Calendar
    @ObservationIgnored public var clock: () -> Date
    @ObservationIgnored private let store: DatabaseStore?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var savingDisabled = false
    @ObservationIgnored private var lastCoalesceKey: String?
    @ObservationIgnored private var lastCoalesceTime = Date.distantPast

    public init(store: DatabaseStore?, initial: Database = Database(), calendar: Calendar = .current,
                clock: @escaping () -> Date = Date.init) {
        self.store = store; self.db = initial; self.calendar = calendar; self.clock = clock
    }

    /// Loads from disk with recovery: unreadable files are quarantined (never deleted) and the newest valid backup is used.
    public static func bootstrap(store: DatabaseStore) -> AppModel {
        do {
            let model = AppModel(store: store, initial: try store.load())
            model.backupIfStale()
            return model
        } catch StoreError.unsupportedVersion(let v) {
            let m = AppModel(store: store)
            m.savingDisabled = true
            m.lastError = StoreError.unsupportedVersion(v).localizedDescription + " Saving is disabled for this session."
            return m
        } catch {
            let moved = store.quarantineDatabase()
            for url in store.backups() {
                if let db = try? DatabaseStore.read(from: url) {
                    let m = AppModel(store: store, initial: db)
                    m.startupNotice = "Your data file was unreadable\(moved.map { " (kept as \($0.lastPathComponent))" } ?? ""). Restored from backup \(url.lastPathComponent)."
                    m.saveNow()
                    return m
                }
            }
            let m = AppModel(store: store)
            m.startupNotice = "Your data file was unreadable\(moved.map { " and was kept as \($0.lastPathComponent)" } ?? ""), and no valid backup was found. Starting empty."
            return m
        }
    }

    private func backupIfStale() {
        guard let store, store.hasDatabase, !db.lists.isEmpty else { return }
        if let last = store.latestBackupDate(), clock().timeIntervalSince(last) < 12 * 3600 { return }
        _ = try? store.createBackup(of: db, date: clock())
    }

    // MARK: Core mutation / undo / save

    public func mutate(_ name: String, coalescing key: String? = nil, _ body: (inout Database) -> Void) {
        let old = db
        var new = db
        body(&new)
        guard new != old else { return }
        db = new
        registerUndo(old, name: name, key: key)
        didChange()
    }

    private func registerUndo(_ snapshot: Database, name: String, key: String?) {
        let now = clock()
        if let key, key == lastCoalesceKey, now.timeIntervalSince(lastCoalesceTime) < 2 { lastCoalesceTime = now; return }
        lastCoalesceKey = key; lastCoalesceTime = now
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restore(snapshot, name: name) }
        }
        undoManager.setActionName(name)
    }

    private func restore(_ snapshot: Database, name: String) {
        let current = db
        db = snapshot
        lastCoalesceKey = nil
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restore(current, name: name) }
        }
        undoManager.setActionName(name)
        didChange()
    }

    private func didChange() {
        onChange?(db)
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    public func saveNow() {
        saveTask?.cancel(); saveTask = nil
        guard let store, !savingDisabled else { return }
        do { try store.save(db) } catch { lastError = "Could not save your data: \(error.localizedDescription)" }
    }

    // MARK: Queries

    public func task(_ id: UUID) -> TaskItem? { db.task(id) }

    // MARK: Lists

    @discardableResult
    public func addList(name: String = "New List") -> UUID {
        let l = TaskList(name: name, createdAt: clock())
        mutate("New List") { $0.lists.append(l) }
        return l.id
    }

    public func renameList(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        mutate("Rename List") { if let i = $0.lists.firstIndex(where: { $0.id == id }) { $0.lists[i].name = n } }
    }

    public func deleteList(_ id: UUID) {
        mutate("Delete List") {
            $0.lists.removeAll { $0.id == id }
            $0.categories.removeAll { $0.listID == id }
            $0.tasks.removeAll { $0.listID == id }
            $0.reviews.removeAll { $0.listID == id }
        }
    }

    public func moveLists(from offsets: IndexSet, to destination: Int) {
        mutate("Reorder Lists") { $0.lists = Self.reordered($0.lists, from: offsets, to: destination) }
    }

    static func reordered<T>(_ items: [T], from offsets: IndexSet, to destination: Int) -> [T] {
        let moving = offsets.sorted().map { items[$0] }
        var rest = items.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        let dest = destination - offsets.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(dest, rest.count)))
        return rest
    }

    // MARK: Categories

    @discardableResult
    public func addCategory(listID: UUID, name: String = "New Category") -> UUID {
        let c = TaskCategory(listID: listID, name: name)
        mutate("New Category") { $0.categories.append(c) }
        return c.id
    }

    public func renameCategory(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        mutate("Rename Category") { if let i = $0.categories.firstIndex(where: { $0.id == id }) { $0.categories[i].name = n } }
    }

    /// Deletes the category and the tasks in it.
    public func deleteCategory(_ id: UUID) {
        mutate("Delete Category") {
            $0.categories.removeAll { $0.id == id }
            $0.tasks.removeAll { $0.categoryID == id }
        }
    }

    /// Moves category `id` before category `before` (or to the end of its list when `before` is nil).
    public func moveCategory(_ id: UUID, before: UUID?) {
        mutate("Move Category") { db in
            guard id != before, let i = db.categories.firstIndex(where: { $0.id == id }) else { return }
            let cat = db.categories.remove(at: i)
            if let b = before, let j = db.categories.firstIndex(where: { $0.id == b }), db.categories[j].listID == cat.listID {
                db.categories.insert(cat, at: j)
            } else if let last = db.categories.lastIndex(where: { $0.listID == cat.listID }) {
                db.categories.insert(cat, at: last + 1)
            } else { db.categories.append(cat) }
        }
    }

    // MARK: Tasks

    @discardableResult
    public func addTask(listID: UUID, categoryID: UUID?, title: String = "New Task") -> UUID {
        let t = TaskItem(listID: listID, categoryID: categoryID, title: title, createdAt: clock())
        mutate("New Task") { db in
            if let last = db.tasks.lastIndex(where: { $0.listID == listID && $0.categoryID == categoryID }) {
                db.tasks.insert(t, at: last + 1)
            } else { db.tasks.append(t) }
        }
        return t.id
    }

    public func updateTask(_ id: UUID, name: String = "Edit Task", coalescing key: String? = nil, _ body: (inout TaskItem) -> Void) {
        mutate(name, coalescing: key ?? "edit.\(id)") { db in
            guard let i = db.tasks.firstIndex(where: { $0.id == id }) else { return }
            var t = db.tasks[i]
            body(&t)
            t.title = t.title.replacingOccurrences(of: "\n", with: " ")
            if t.recurrence != nil { t.isCompleted = false; t.completedAt = nil }
            db.tasks[i] = t
        }
    }

    public func setTitle(_ id: UUID, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        updateTask(id, name: "Rename Task", coalescing: "title.\(id)") { $0.title = t }
    }

    /// Completes (or un-completes) a task. Completing a recurring task records the completion and
    /// advances the due date to the next future occurrence instead of marking it done.
    public func toggleComplete(_ id: UUID) {
        let now = clock(); let cal = calendar
        mutate("Complete Task") { db in
            guard let i = db.tasks.firstIndex(where: { $0.id == id }) else { return }
            var t = db.tasks[i]
            if t.isCompleted {
                db.completions.removeAll { $0.taskID == id && $0.completedAt == t.completedAt }
                t.isCompleted = false; t.completedAt = nil
            } else {
                db.completions.append(CompletionRecord(taskID: id, listID: t.listID, taskTitle: t.title, completedAt: now, dueDate: t.due))
                if let rule = t.recurrence {
                    t.due = RecurrenceEngine.dueAfterCompletion(due: t.due, hasTime: t.dueHasTime, now: now, rule: rule, calendar: cal)
                } else { t.isCompleted = true; t.completedAt = now }
            }
            db.tasks[i] = t
        }
    }

    public func deleteTasks(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        mutate(ids.count == 1 ? "Delete Task" : "Delete Tasks") { $0.tasks.removeAll { ids.contains($0.id) } }
    }

    /// Moves tasks (keeping their relative order) into `categoryID` of `listID`, before task `before` or at the end.
    public func moveTasks(_ ids: Set<UUID>, toList listID: UUID, category categoryID: UUID?, before: UUID? = nil) {
        mutate("Move Tasks") { db in
            if let c = categoryID, !db.categories.contains(where: { $0.id == c && $0.listID == listID }) { return }
            guard !ids.isEmpty, before.map({ !ids.contains($0) }) ?? true else { return }
            var moving = db.tasks.filter { ids.contains($0.id) }
            guard !moving.isEmpty else { return }
            db.tasks.removeAll { ids.contains($0.id) }
            for i in moving.indices { moving[i].listID = listID; moving[i].categoryID = categoryID }
            if let b = before, let j = db.tasks.firstIndex(where: { $0.id == b }) {
                db.tasks.insert(contentsOf: moving, at: j)
            } else if let last = db.tasks.lastIndex(where: { $0.listID == listID && $0.categoryID == categoryID }) {
                db.tasks.insert(contentsOf: moving, at: last + 1)
            } else { db.tasks.append(contentsOf: moving) }
        }
    }

    public func setPriority(_ ids: Set<UUID>, _ p: Priority) {
        mutate("Set Priority") { db in
            for i in db.tasks.indices where ids.contains(db.tasks[i].id) { db.tasks[i].priority = p }
        }
    }

    /// Sets a reminder on many tasks at once. Completed tasks are skipped; recurring tasks never get a nudge.
    /// With `keepExistingDue`, tasks that already have a due date keep it (and its time).
    public func setReminder(_ ids: Set<UUID>, date: Date, hour: Int, minute: Int,
                            nudge: NotificationSchedule.Nudge, keepExistingDue: Bool = true) {
        let cal = calendar
        mutate("Set Reminder") { db in
            for i in db.tasks.indices where ids.contains(db.tasks[i].id) && !db.tasks[i].isCompleted {
                var t = db.tasks[i]
                if t.due == nil || !keepExistingDue { t.due = cal.startOfDay(for: date); t.dueHasTime = false }
                t.notification = NotificationSchedule(nudge: t.recurrence == nil ? nudge : .none, hour: hour, minute: minute)
                db.tasks[i] = t
            }
        }
    }

    // MARK: Weekly reviews

    public func addReview(listID: UUID) {
        mutate("Add Weekly Review") { $0.reviews.append(WeeklyReview(listID: listID)) }
    }
    public func updateReview(_ id: UUID, _ body: (inout WeeklyReview) -> Void) {
        mutate("Edit Weekly Review", coalescing: "review.\(id)") {
            if let i = $0.reviews.firstIndex(where: { $0.id == id }) { body(&$0.reviews[i]) }
        }
    }
    public func deleteReview(_ id: UUID) { mutate("Delete Weekly Review") { $0.reviews.removeAll { $0.id == id } } }

    // MARK: Import / export / backup

    public func parseMarkdown(_ text: String) -> ParsedDocument { MarkdownParser(calendar: calendar).parse(text) }

    public func makeImportPlan(markdown: String, target: ImportTarget) -> ImportPlan {
        ImportPlan.make(document: parseMarkdown(markdown), target: target, database: db)
    }

    /// Applies the plan to a copy and swaps it in only on success. A safety backup is written first.
    @discardableResult
    public func applyImport(_ plan: ImportPlan, skipDuplicates: Bool = true,
                            defaultReminder: NotificationSchedule? = nil) -> ImportSummary {
        if let store, store.hasDatabase { _ = try? store.createBackup(of: db, date: clock()) }
        let (newDB, summary) = plan.applying(to: db, skipDuplicates: skipDuplicates, defaultReminder: defaultReminder, now: clock(), calendar: calendar)
        mutate("Import Markdown") { $0 = newDB }
        return summary
    }

    public func exportMarkdown(lists: [TaskList], includeCompleted: Bool = true) -> String {
        MarkdownExporter(calendar: calendar).export(lists: lists, in: db, includeCompleted: includeCompleted)
    }

    public func backUp(to url: URL) {
        guard let store else { return }
        do { try store.exportBackup(db, to: url) } catch { lastError = "Backup failed: \(error.localizedDescription)" }
    }

    /// Validates the file fully before replacing anything. Undoable.
    public func restore(from url: URL) {
        do {
            let restored = try DatabaseStore.read(from: url)
            if let store, store.hasDatabase { _ = try? store.createBackup(of: db, date: clock()) }
            mutate("Restore Backup") { $0 = restored }
        } catch { lastError = "Could not restore: \(error.localizedDescription)" }
    }

    public var storeDirectory: URL? { store?.directory }
}
