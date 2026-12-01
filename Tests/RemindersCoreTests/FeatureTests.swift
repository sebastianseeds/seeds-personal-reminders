import XCTest
@testable import RemindersCore

@MainActor
final class FeatureTests: XCTestCase {
    let cal = TestEnv.calendar()
    let now = TestEnv.date(2026, 12, 1, 10, 0)

    func write(_ data: Data, _ name: String = "t.md") throws -> URL {
        let u = TestEnv.tempDir().appendingPathComponent(name); try data.write(to: u); return u
    }

    // MARK: file reading

    func testReadsMarkdownAndStripsBOM() throws {
        XCTAssertEqual(try MarkdownFile.read(write(Data("\u{FEFF}# A\n".utf8))), "# A\n")
    }
    func testRejectsBinaryAndNonUTF8() throws {
        XCTAssertThrowsError(try MarkdownFile.read(write(Data([0x23, 0x00, 0x41]))))
        XCTAssertThrowsError(try MarkdownFile.read(write(Data([0xFF, 0xFE, 0xFD, 0x80]))))
    }
    func testRejectsOversizedFile() throws {
        let big = Data(repeating: 0x61, count: MarkdownFile.maxBytes + 1)
        XCTAssertThrowsError(try MarkdownFile.read(write(big))) { XCTAssertTrue("\($0)".contains("too large")) }
    }
    func testMissingFileThrows() {
        XCTAssertThrowsError(try MarkdownFile.read(URL(fileURLWithPath: "/nonexistent/x.md")))
    }
    func testLooksLikeMarkdown() {
        XCTAssertTrue(MarkdownFile.looksLikeMarkdown("# A\n- [ ] x"))
        XCTAssertTrue(MarkdownFile.looksLikeMarkdown("- [x] done"))
        XCTAssertFalse(MarkdownFile.looksLikeMarkdown("https://example.com\nhello"))
        XCTAssertFalse(MarkdownFile.looksLikeMarkdown(""))
    }

    func testExampleFileLoadsAndParses() throws {
        // Examples/PersonalAdmin.md is what build_app.sh bundles as the app's example.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try MarkdownFile.read(repo.appendingPathComponent("Examples/PersonalAdmin.md"))
        XCTAssertEqual(text, try TestEnv.fixture("PersonalAdmin"), "bundled example must match the test fixture")
        XCTAssertEqual(MarkdownParser(calendar: cal).parse(text).taskCount, 16)
        XCTAssertThrowsError(try MarkdownFile.example(in: Bundle(for: FeatureTests.self)))  // not bundled here: clear error
    }

    // MARK: default reminder on import

    func testImportDefaultReminder() throws {
        let md = "# L\n- [ ] plain\n- [ ] has own\n  - due: 2026-12-10\n  - notify: weekly 08:00\n- [x] done\n- [ ] recurring\n  - repeat: weekly\n"
        let plan = ImportPlan.make(document: MarkdownParser(calendar: cal).parse(md), target: .byHeading(defaultListName: "x"), database: Database())
        let remind = NotificationSchedule(nudge: .daily, hour: 9, minute: 0)
        let (db, _) = plan.applying(to: Database(), defaultReminder: remind, now: now, calendar: cal)
        let by = Dictionary(uniqueKeysWithValues: db.tasks.map { ($0.title, $0) })
        XCTAssertEqual(by["plain"]?.notification, remind)
        XCTAssertEqual(by["plain"]?.due, cal.startOfDay(for: now))
        XCTAssertEqual(by["has own"]?.notification, NotificationSchedule(nudge: .weekly, hour: 8, minute: 0))
        XCTAssertNil(by["done"]?.notification)
        XCTAssertNil(by["recurring"]?.notification)
        // Without the option nothing is added.
        let (plain, _) = plan.applying(to: Database(), now: now, calendar: cal)
        XCTAssertNil(plain.tasks.first { $0.title == "plain" }?.notification)
    }

    func testDefaultReminderProducesPersistentNotification() throws {
        let plan = ImportPlan.make(document: MarkdownParser(calendar: cal).parse("# L\n- [ ] a\n- [ ] b\n"), target: .byHeading(defaultListName: "x"), database: Database())
        let (db, _) = plan.applying(to: Database(), defaultReminder: NotificationSchedule(nudge: .daily, hour: 9, minute: 0), now: now, calendar: cal)
        // 10:00 on the due day: today's 09:00 has passed, so OS-level repeating triggers take over (one per task, no duplicates).
        let p = NotificationPlanner.plan(db, now: now, calendar: cal)
        XCTAssertEqual(p.count, 2); XCTAssertTrue(p.allSatisfy { $0.repeats })
        // Completing removes it.
        var done = db; done.tasks[0].isCompleted = true
        XCTAssertEqual(NotificationPlanner.plan(done, now: now, calendar: cal).count, 1)
    }

    // MARK: bulk reminders

    func testBulkSetReminder() {
        let m = AppModel(store: nil, calendar: cal, clock: { self.now })
        let l = m.addList()
        let a = m.addTask(listID: l, categoryID: nil, title: "a")
        let b = m.addTask(listID: l, categoryID: nil, title: "b")
        let r = m.addTask(listID: l, categoryID: nil, title: "r")
        let c = m.addTask(listID: l, categoryID: nil, title: "c")
        m.updateTask(b) { $0.due = TestEnv.date(2026, 12, 20, 15, 30); $0.dueHasTime = true }
        m.updateTask(r) { $0.recurrence = .weekly; $0.due = TestEnv.date(2026, 12, 8) }
        m.toggleComplete(c)
        m.setReminder([a, b, r, c], date: TestEnv.date(2026, 12, 5, 14), hour: 7, minute: 45, nudge: .daily)
        XCTAssertEqual(m.task(a)?.due, TestEnv.date(2026, 12, 5))
        XCTAssertEqual(m.task(a)?.notification, NotificationSchedule(nudge: .daily, hour: 7, minute: 45))
        XCTAssertEqual(m.task(b)?.due, TestEnv.date(2026, 12, 20, 15, 30), "existing due is kept")
        XCTAssertEqual(m.task(r)?.notification?.nudge, NotificationSchedule.Nudge.none, "recurring tasks never nudge")
        XCTAssertNil(m.task(c)?.notification, "completed tasks untouched")
        m.setReminder([b], date: TestEnv.date(2026, 12, 6), hour: 9, minute: 0, nudge: .weekly, keepExistingDue: false)
        XCTAssertEqual(m.task(b)?.due, TestEnv.date(2026, 12, 6)); XCTAssertFalse(m.task(b)!.dueHasTime)
    }

    // MARK: desktop panel

    func testDesktopPanelLogic() {
        let l1 = TaskList(name: "A"), l2 = TaskList(name: "B")
        let tasks = [
            TaskItem(listID: l1.id, title: "undated"),
            TaskItem(listID: l1.id, title: "later", due: TestEnv.date(2026, 12, 9)),
            TaskItem(listID: l1.id, title: "overdue", due: TestEnv.date(2026, 11, 20)),
            TaskItem(listID: l1.id, title: "done", isCompleted: true),
            TaskItem(listID: l1.id, title: "weekly not due", due: TestEnv.date(2026, 12, 8), recurrence: .weekly),
            TaskItem(listID: l1.id, title: "weekly due", due: TestEnv.date(2026, 12, 1), recurrence: .weekly),
            TaskItem(listID: l2.id, title: "other list"),
        ]
        let db = Database(lists: [l1, l2], tasks: tasks)
        XCTAssertEqual(DesktopPanelLogic.tasks(in: db, listID: l1.id, now: now, calendar: cal).map(\.title),
                       ["overdue", "weekly due", "later", "undated"])
        XCTAssertEqual(DesktopPanelLogic.tasks(in: db, listID: nil, now: now, calendar: cal).count, 5)
        XCTAssertTrue(DesktopPanelLogic.tasks(in: Database(lists: [l1]), listID: nil, now: now, calendar: cal).isEmpty)
        XCTAssertTrue(DesktopPanelLogic.shouldShow(enabled: true, tasks: tasks))
        XCTAssertFalse(DesktopPanelLogic.shouldShow(enabled: false, tasks: tasks))
        XCTAssertTrue(DesktopPanelLogic.shouldShow(enabled: true, tasks: []))
    }
}

final class PrimaryListTests: XCTestCase {
    let cal = TestEnv.calendar()
    let now = TestEnv.date(2026, 12, 1, 10, 0)

    func testCountAndFallback() {
        let a = TaskList(name: "A"), b = TaskList(name: "B")
        let db = Database(lists: [a, b], tasks: [
            TaskItem(listID: a.id, title: "1"), TaskItem(listID: a.id, title: "2", isCompleted: true),
            TaskItem(listID: a.id, title: "wk", due: TestEnv.date(2026, 12, 8), recurrence: .weekly),
            TaskItem(listID: b.id, title: "3"), TaskItem(listID: b.id, title: "4"),
        ])
        XCTAssertEqual(PrimaryList.count(in: db, primaryID: a.id, now: now, calendar: cal), 1)
        XCTAssertEqual(PrimaryList.count(in: db, primaryID: b.id, now: now, calendar: cal), 2)
        XCTAssertEqual(PrimaryList.count(in: db, primaryID: UUID(), now: now, calendar: cal), 1, "falls back to first list")
        XCTAssertEqual(PrimaryList.count(in: db, primaryID: nil, now: now, calendar: cal), 1)
        XCTAssertEqual(PrimaryList.count(in: Database(), primaryID: nil, now: now, calendar: cal), 0)
    }

    func testLabel() {
        XCTAssertEqual(PrimaryList.label(0), "0"); XCTAssertEqual(PrimaryList.label(999), "999")
        XCTAssertEqual(PrimaryList.label(1000), "999+")
    }
}
