import XCTest
@testable import RemindersCore

@MainActor
final class StoreAndModelTests: XCTestCase {
    let cal = TestEnv.calendar()
    var now = TestEnv.date(2026, 12, 1, 10, 0)

    func testSaveLoadRoundTrip() throws {
        let store = DatabaseStore(directory: TestEnv.tempDir())
        XCTAssertEqual(try store.load(), Database())
        var db = Database()
        let l = TaskList(name: "L", createdAt: now)
        db.lists = [l]
        db.tasks = [TaskItem(listID: l.id, title: "t", due: now, recurrence: .weekly, notification: NotificationSchedule(nudge: .daily), createdAt: now)]
        try store.save(db)
        XCTAssertEqual(try store.load(), db)
    }

    func testCorruptFileIsQuarantinedAndBackupRestored() throws {
        let dir = TestEnv.tempDir()
        let store = DatabaseStore(directory: dir)
        var db = Database(); db.lists = [TaskList(name: "Saved")]
        try store.save(db)
        try store.createBackup(of: db)
        try Data("{ not json".utf8).write(to: store.databaseURL)
        let model = AppModel.bootstrap(store: store)
        XCTAssertEqual(model.db.lists.map(\.name), ["Saved"])
        XCTAssertNotNil(model.startupNotice)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("reminders-unreadable-") })
    }

    func testNewerSchemaIsNeverOverwritten() throws {
        let dir = TestEnv.tempDir()
        let store = DatabaseStore(directory: dir)
        try Data(#"{"schemaVersion": 99, "lists": []}"#.utf8).write(to: store.databaseURL)
        let model = AppModel.bootstrap(store: store)
        model.addList(name: "x"); model.saveNow()
        XCTAssertTrue(try String(contentsOf: store.databaseURL, encoding: .utf8).contains("99"))
        XCTAssertNotNil(model.lastError)
    }

    func testBackupPruningAndRestore() throws {
        let store = DatabaseStore(directory: TestEnv.tempDir()); store.maxBackups = 3
        var db = Database()
        for i in 0..<6 { db.lists = [TaskList(name: "v\(i)")]; try store.createBackup(of: db, date: Date(timeIntervalSince1970: Double(1_700_000_000 + i * 100))) }
        XCTAssertEqual(store.backups().count, 3)

        let model = AppModel(store: store, calendar: cal)
        model.addList(name: "current")
        let target = store.directory.appendingPathComponent("manual.json")
        model.backUp(to: target)
        model.addList(name: "later")
        model.restore(from: target)
        XCTAssertEqual(model.db.lists.map(\.name), ["current"])
        // Garbage backup is rejected without changing data.
        let bad = store.directory.appendingPathComponent("bad.json"); try Data("nope".utf8).write(to: bad)
        model.restore(from: bad)
        XCTAssertEqual(model.db.lists.map(\.name), ["current"]); XCTAssertNotNil(model.lastError)
    }

    func makeModel() -> AppModel {
        let m = AppModel(store: nil, calendar: cal, clock: { self.now })
        return m
    }

    func undoable(_ m: AppModel, _ body: () -> Void) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))  // close the implicit per-event undo group
        body()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    func testCompletingOneTimeTask() {
        let m = makeModel(); let l = m.addList(); let t = m.addTask(listID: l, categoryID: nil)
        m.toggleComplete(t)
        XCTAssertTrue(m.task(t)!.isCompleted); XCTAssertEqual(m.db.completions.count, 1)
        m.toggleComplete(t)
        XCTAssertFalse(m.task(t)!.isCompleted); XCTAssertEqual(m.db.completions.count, 0)
    }

    func testCompletingRecurringTaskAdvancesAndRecordsHistory() {
        let m = makeModel(); let l = m.addList(); let t = m.addTask(listID: l, categoryID: nil)
        m.updateTask(t) { $0.recurrence = .daily; $0.due = TestEnv.date(2026, 11, 1, 9); $0.dueHasTime = true }
        m.toggleComplete(t)
        let task = m.task(t)!
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(task.due, TestEnv.date(2026, 12, 2, 9))
        XCTAssertEqual(m.db.completions.count, 1)
        XCTAssertEqual(m.db.tasks.count, 1, "no duplicate occurrences")
    }

    func testDeleteCategoryDeletesItsTasksAndUndoRestores() {
        let m = makeModel(); let l = m.addList(); let c = m.addCategory(listID: l)
        m.addTask(listID: l, categoryID: c); m.addTask(listID: l, categoryID: nil)
        let before = m.db
        undoable(m) { m.deleteCategory(c) }
        XCTAssertEqual(m.db.tasks.count, 1); XCTAssertTrue(m.db.categories.isEmpty)
        m.undoManager.undo()
        XCTAssertEqual(m.db, before)
        m.undoManager.redo()
        XCTAssertEqual(m.db.tasks.count, 1)
    }

    func testMoveTasksBetweenCategoriesPreservesOrderAndSupportsMultiple() {
        let m = makeModel(); let l = m.addList(); let a = m.addCategory(listID: l, name: "A"); let b = m.addCategory(listID: l, name: "B")
        let t1 = m.addTask(listID: l, categoryID: a, title: "1"), t2 = m.addTask(listID: l, categoryID: a, title: "2")
        let t3 = m.addTask(listID: l, categoryID: b, title: "3")
        m.moveTasks([t1, t2], toList: l, category: b, before: t3)
        XCTAssertEqual(m.db.tasks(in: l, category: b).map(\.title), ["1", "2", "3"])
        XCTAssertTrue(m.db.tasks(in: l, category: a).isEmpty)
        m.moveTasks([t3], toList: l, category: a)
        XCTAssertEqual(m.db.tasks(in: l, category: a).map(\.title), ["3"])
    }

    func testReorderListsAndCategories() {
        let m = makeModel()
        let a = m.addList(name: "A"), b = m.addList(name: "B"), c = m.addList(name: "C")
        m.moveLists(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(m.db.lists.map(\.id), [c, a, b])
        let l = a
        let x = m.addCategory(listID: l, name: "x"), y = m.addCategory(listID: l, name: "y")
        m.moveCategory(y, before: x)
        XCTAssertEqual(m.db.categories(in: l).map(\.name), ["y", "x"])
    }

    func testDeleteListCascades() {
        let m = makeModel(); let l = m.addList(); let c = m.addCategory(listID: l)
        m.addTask(listID: l, categoryID: c); m.addReview(listID: l)
        m.deleteList(l)
        XCTAssertTrue(m.db.categories.isEmpty && m.db.tasks.isEmpty && m.db.reviews.isEmpty && m.db.lists.isEmpty)
    }

    func testAutosaveOnTermination() throws {
        let store = DatabaseStore(directory: TestEnv.tempDir())
        let m = AppModel(store: store, calendar: cal)
        m.addList(name: "Persist me")
        m.saveNow()
        XCTAssertEqual(try store.load().lists.map(\.name), ["Persist me"])
    }
}
