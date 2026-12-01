import XCTest
@testable import RemindersCore

final class MarkdownParserTests: XCTestCase {
    let cal = TestEnv.calendar()
    var parser: MarkdownParser { MarkdownParser(calendar: cal) }

    func testPersonalAdminFixture() throws {
        let doc = parser.parse(try TestEnv.fixture("PersonalAdmin"))
        XCTAssertEqual(doc.lists.count, 1)
        XCTAssertEqual(doc.lists[0].name, "Personal Admin")
        XCTAssertEqual(doc.lists[0].categories.map(\.name), ["Correspondence", "House & Property", "Office & Library", "Weekly Maintenance"])
        XCTAssertEqual(doc.lists[0].categories.map { $0.tasks.count }, [3, 5, 5, 3])
        XCTAssertEqual(doc.taskCount, 16)
        XCTAssertTrue(doc.diagnostics.isEmpty, "\(doc.diagnostics)")
        let weekly = doc.lists[0].categories[3].tasks
        XCTAssertTrue(weekly.allSatisfy { $0.recurrence == .weekly })
        XCTAssertTrue(weekly[2].notes.hasPrefix("Current project is an iPhone geofencing app"))
        XCTAssertEqual(doc.lists[0].categories[0].tasks[2].title, "Respond to Shawn and Sam and cancel New Year's plans this year")
    }

    func testCompletedAndMetadata() {
        let md = """
        # L
        ## C
        - [x] Done thing
          - done: 2026-03-01 08:30
        - [ ] Full
          - due: 2026-12-05 09:00
          - repeat: every 2 weeks on mon, thu
          - priority: high
          - notify: daily 07:30
          - notes: line one
            line two
        """
        let doc = parser.parse(md)
        let tasks = doc.lists[0].categories[0].tasks
        XCTAssertTrue(tasks[0].isCompleted)
        XCTAssertEqual(tasks[0].completedAt, TestEnv.date(2026, 3, 1, 8, 30))
        let t = tasks[1]
        XCTAssertEqual(t.due, TestEnv.date(2026, 12, 5, 9, 0)); XCTAssertTrue(t.dueHasTime)
        XCTAssertEqual(t.recurrence, RecurrenceRule(unit: .week, interval: 2, weekdays: [2, 5]))
        XCTAssertEqual(t.priority, .high)
        XCTAssertEqual(t.notification, NotificationSchedule(nudge: .daily, hour: 7, minute: 30))
        XCTAssertEqual(t.notes, "line one\nline two")
        XCTAssertTrue(doc.diagnostics.isEmpty, "\(doc.diagnostics)")
    }

    func testPlainChecklistWithoutHeadings() {
        let doc = parser.parse("- [ ] a\n- [x] b\n")
        XCTAssertEqual(doc.lists.count, 1)
        XCTAssertNil(doc.lists[0].name)
        XCTAssertNil(doc.lists[0].categories[0].name)
        XCTAssertEqual(doc.lists[0].categories[0].tasks.map(\.title), ["a", "b"])
        XCTAssertEqual(doc.lists[0].categories[0].tasks.map(\.isCompleted), [false, true])
    }

    func testMalformedMetadataIsReportedAndKept() {
        let md = """
        # L
        - [ ] Task
          - due: next tuesday
          - repeat: sometimes
          - priority: urgent
          - notify: loudly
          - colour: red
        """
        let doc = parser.parse(md)
        XCTAssertEqual(doc.diagnostics.filter { $0.severity == .warning }.count, 4)
        XCTAssertEqual(doc.diagnostics.filter { $0.severity == .info }.count, 1)
        let t = doc.lists[0].categories[0].tasks[0]
        XCTAssertNil(t.due); XCTAssertNil(t.recurrence)
        for kept in ["due: next tuesday", "repeat: sometimes", "priority: urgent", "notify: loudly", "colour: red"] {
            XCTAssertTrue(t.notes.contains(kept), "missing \(kept) in \(t.notes)")
        }
    }

    func testNoContentIsSilentlyDropped() {
        let md = """
        # L
        ### Odd heading
        Loose paragraph
        - plain bullet
        1. numbered
        - [ ] Real
            - [ ] nested
          free text
        - [ ]
        """
        let doc = parser.parse(md)
        let titles = doc.lists[0].categories[0].tasks.map(\.title)
        XCTAssertEqual(titles, ["Odd heading", "Loose paragraph", "plain bullet", "numbered", "Real"])
        XCTAssertEqual(doc.lists[0].categories[0].tasks[4].notes, "- [ ] nested\nfree text")
        XCTAssertTrue(doc.diagnostics.contains { $0.message.contains("Empty checkbox") })
    }

    func testInvalidCalendarDateRejected() {
        let doc = parser.parse("- [ ] x\n  - due: 2026-02-30")
        XCTAssertNil(doc.lists[0].categories[0].tasks[0].due)
        XCTAssertTrue(doc.hasWarnings)
    }

    func testNotifyWithoutDueWarns() {
        let doc = parser.parse("- [ ] x\n  - notify: on")
        XCTAssertTrue(doc.diagnostics.contains { $0.message.contains("no due date") })
    }

    func testMultipleListsAndCRLF() {
        let doc = parser.parse("# A\r\n## c\r\n- [ ] one\r\n# B\r\n- [ ] two\r\n")
        XCTAssertEqual(doc.lists.map(\.name), ["A", "B"])
        XCTAssertEqual(doc.taskCount, 2)
    }

    func testGarbageInputNeverCrashes() {
        for s in ["", "\n\n", "#", "# ", "- [", "- [x", "\t\t- [ ] a\n\t\t\t- b: c", "####### x", "\u{0}\u{1}", String(repeating: "- [ ] x\n", count: 2000)] {
            _ = parser.parse(s)
        }
    }

    func testRecurrenceRuleParsingRoundTrip() throws {
        for s in ["daily", "weekly", "monthly", "yearly", "every 3 days", "weekly on mon,thu", "every 2 weeks on tue", "every 6 months"] {
            XCTAssertEqual(try RecurrenceRule(markdown: s).markdown, s)
        }
        XCTAssertEqual(try RecurrenceRule(markdown: "Weekly on Monday and Friday"), RecurrenceRule(unit: .week, weekdays: [2, 6]))
        XCTAssertThrowsError(try RecurrenceRule(markdown: "monthly on mon"))
        XCTAssertThrowsError(try RecurrenceRule(markdown: "every 0 days"))
    }
}
