import XCTest
@testable import RemindersCore

@MainActor
final class ImportExportTests: XCTestCase {
    let cal = TestEnv.calendar()
    let now = TestEnv.date(2026, 12, 1, 10, 0)

    func importFixture(into db: Database = Database(), target: ImportTarget = .byHeading(defaultListName: "Imported")) throws -> (Database, ImportSummary, ImportPlan) {
        let doc = MarkdownParser(calendar: cal).parse(try TestEnv.fixture("PersonalAdmin"))
        let plan = ImportPlan.make(document: doc, target: target, database: db)
        let (out, summary) = plan.applying(to: db, now: now, calendar: cal)
        return (out, summary, plan)
    }

    func testImportCreatesListCategoriesTasksInOrder() throws {
        let (db, summary, _) = try importFixture()
        XCTAssertEqual(summary.listsCreated, 1); XCTAssertEqual(summary.categoriesCreated, 4); XCTAssertEqual(summary.tasksAdded, 16)
        XCTAssertEqual(db.lists.map(\.name), ["Personal Admin"])
        XCTAssertEqual(db.categories.map(\.name), ["Correspondence", "House & Property", "Office & Library", "Weekly Maintenance"])
        XCTAssertEqual(db.tasks.first?.title, "Call/text Maria about ISR opportunities")
        XCTAssertEqual(db.tasks.last?.title, "Update software projects on whiteboard")
    }

    func testRecurringTaskWithoutDueGetsFirstDue() throws {
        let (db, _, _) = try importFixture()
        let weekly = db.tasks.filter { $0.recurrence != nil }
        XCTAssertEqual(weekly.count, 3)
        XCTAssertTrue(weekly.allSatisfy { $0.due == cal.startOfDay(for: now) && !$0.dueHasTime })
    }

    func testRoundTripPreservesEverything() throws {
        var db = Database()
        let list = TaskList(name: "Mixed", createdAt: now)
        let c1 = TaskCategory(listID: list.id, name: "Alpha"), c2 = TaskCategory(listID: list.id, name: "Beta")
        db.lists = [list]; db.categories = [c1, c2]
        db.tasks = [
            TaskItem(listID: list.id, categoryID: nil, title: "Loose task"),
            TaskItem(listID: list.id, categoryID: c1.id, title: "Everything", notes: "first\nsecond", due: TestEnv.date(2026, 12, 24, 17, 45),
                     dueHasTime: true, priority: .medium, recurrence: RecurrenceRule(unit: .week, interval: 2, weekdays: [2, 4]),
                     notification: NotificationSchedule(nudge: .weekly, hour: 8, minute: 15)),
            TaskItem(listID: list.id, categoryID: c1.id, title: "Date only", due: TestEnv.date(2027, 1, 2), priority: .high,
                     notification: NotificationSchedule()),
            TaskItem(listID: list.id, categoryID: c2.id, title: "Finished", isCompleted: true, completedAt: TestEnv.date(2026, 11, 30, 9, 5)),
        ]
        let md = MarkdownExporter(calendar: cal).export(list: list, in: db)
        let doc = MarkdownParser(calendar: cal).parse(md)
        XCTAssertTrue(doc.diagnostics.isEmpty, "\(doc.diagnostics)\n\(md)")
        let plan = ImportPlan.make(document: doc, target: .byHeading(defaultListName: "x"), database: Database())
        let (out, _) = plan.applying(to: Database(), now: now, calendar: cal)

        XCTAssertEqual(out.lists.map(\.name), ["Mixed"])
        XCTAssertEqual(out.categories.map(\.name), ["Alpha", "Beta"])
        func strip(_ d: Database) -> [[String]] {
            d.tasks.map { t in
                [d.categories.first { $0.id == t.categoryID }?.name ?? "-", t.title, t.notes, "\(t.isCompleted)", "\(String(describing: t.due))", "\(t.dueHasTime)",
                 "\(t.priority)", "\(String(describing: t.recurrence))", "\(String(describing: t.notification))", "\(String(describing: t.completedAt))"]
            }
        }
        XCTAssertEqual(strip(out), strip(db), md)
        // Second export is byte-identical.
        XCTAssertEqual(MarkdownExporter(calendar: cal).export(list: out.lists[0], in: out), md)
    }

    func testFixtureExportReimportIsStable() throws {
        let (db, _, _) = try importFixture()
        let md1 = MarkdownExporter(calendar: cal).export(list: db.lists[0], in: db)
        let (db2, _, _) = (try { () throws -> (Database, ImportSummary, ImportPlan) in
            let plan = ImportPlan.make(document: MarkdownParser(calendar: cal).parse(md1), target: .byHeading(defaultListName: "x"), database: Database())
            let (d, s) = plan.applying(to: Database(), now: now, calendar: cal); return (d, s, plan) }())
        XCTAssertEqual(MarkdownExporter(calendar: cal).export(list: db2.lists[0], in: db2), md1)
        XCTAssertEqual(db2.tasks.map(\.title), db.tasks.map(\.title))
    }

    // MARK: duplicates

    func testReimportDetectsAllDuplicatesAndSkipsThem() throws {
        let (db, _, _) = try importFixture()
        let (db2, summary, plan) = try importFixture(into: db)
        XCTAssertEqual(plan.duplicateCount, 16)
        XCTAssertEqual(summary.tasksAdded, 0); XCTAssertEqual(summary.duplicatesSkipped, 16); XCTAssertEqual(summary.listsCreated, 0)
        XCTAssertEqual(db2.tasks.count, 16); XCTAssertEqual(db2.lists.count, 1); XCTAssertEqual(db2.categories.count, 4)
    }

    func testDuplicateDetectionIsFuzzyAndOptional() throws {
        var db = Database()
        let l = TaskList(name: "Home"); db.lists = [l]
        db.tasks = [TaskItem(listID: l.id, title: "Buy  MILK!")]
        let doc = MarkdownParser(calendar: cal).parse("- [ ] buy milk\n- [ ] Buy eggs\n")
        let plan = ImportPlan.make(document: doc, target: .existingList(l.id), database: db)
        XCTAssertEqual(plan.duplicateCount, 1)
        XCTAssertEqual(plan.applying(to: db, skipDuplicates: true).summary.tasksAdded, 1)
        XCTAssertEqual(plan.applying(to: db, skipDuplicates: false).summary.tasksAdded, 2)
    }

    func testDuplicatesAreScopedToTheTargetList() throws {
        var db = Database()
        let other = TaskList(name: "Other"); db.lists = [other]
        db.tasks = [TaskItem(listID: other.id, title: "Same title")]
        let plan = ImportPlan.make(document: MarkdownParser(calendar: cal).parse("# New\n- [ ] Same title"), target: .byHeading(defaultListName: "x"), database: db)
        XCTAssertEqual(plan.duplicateCount, 0)
    }

    func testImportIntoExistingListMergesCategoriesByName() throws {
        var db = Database()
        let l = TaskList(name: "Mine"); let c = TaskCategory(listID: l.id, name: "House & Property")
        db.lists = [l]; db.categories = [c]
        let (out, summary, _) = try importFixture(into: db, target: .existingList(l.id))
        XCTAssertEqual(out.lists.count, 1)
        XCTAssertEqual(summary.categoriesCreated, 3)
        XCTAssertEqual(out.tasks.filter { $0.categoryID == c.id }.count, 5)
    }

    func testCompletedImportCreatesHistory() throws {
        let doc = MarkdownParser(calendar: cal).parse("# L\n- [x] finished\n")
        let (db, _) = ImportPlan.make(document: doc, target: .byHeading(defaultListName: "x"), database: Database()).applying(to: Database(), now: now, calendar: cal)
        XCTAssertEqual(db.tasks[0].completedAt, now)
        XCTAssertEqual(db.completions.count, 1)
    }

    // MARK: safety

    func testMalformedImportNeverTouchesExistingData() throws {
        let model = AppModel(store: nil, calendar: cal, clock: { self.now })
        let l = model.addList(name: "Keep"); model.addTask(listID: l, categoryID: nil, title: "Precious")
        let before = model.db
        for junk in ["", "\u{0}###\n- [", "# \n## \n- [ ]\n  - due: ???"] {
            let plan = model.makeImportPlan(markdown: junk, target: .byHeading(defaultListName: "J"))
            if plan.isEmpty { continue }
            _ = plan  // preview only; nothing applied
        }
        XCTAssertEqual(model.db, before)
        let plan = model.makeImportPlan(markdown: "# Keep\n- [ ] Extra\n  - due: garbage", target: .byHeading(defaultListName: "J"))
        model.applyImport(plan)
        XCTAssertTrue(model.db.tasks.contains { $0.title == "Precious" })
        XCTAssertTrue(model.db.tasks.contains { $0.title == "Extra" && $0.notes.contains("due: garbage") })
    }
}
