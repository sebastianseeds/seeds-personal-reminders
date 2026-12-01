import XCTest
@testable import RemindersCore

final class RecurrenceTests: XCTestCase {
    let cal = TestEnv.calendar()
    func d(_ y: Int, _ m: Int, _ dd: Int, _ h: Int = 0, _ mi: Int = 0) -> Date { TestEnv.date(y, m, dd, h, mi) }
    func next(_ ref: Date, _ anchor: Date, _ r: RecurrenceRule) -> Date? {
        RecurrenceEngine.nextOccurrence(after: ref, anchor: anchor, rule: r, calendar: cal)
    }

    func testDaily() {
        XCTAssertEqual(next(d(2026, 12, 1, 12), d(2026, 12, 1, 9), .daily), d(2026, 12, 2, 9))
        XCTAssertEqual(next(d(2026, 12, 1, 8), d(2026, 12, 1, 9), .daily), d(2026, 12, 1, 9))
        XCTAssertEqual(next(d(2027, 12, 1, 12), d(2026, 12, 1, 9), .daily), d(2027, 12, 2, 9))
    }

    func testCustomInterval() {
        let r = RecurrenceRule(unit: .day, interval: 3)
        XCTAssertEqual(next(d(2026, 12, 2), d(2026, 12, 1, 9), r), d(2026, 12, 4, 9))
        XCTAssertEqual(next(d(2026, 12, 4, 9), d(2026, 12, 1, 9), r), d(2026, 12, 7, 9))
    }

    func testWeeklyWithoutWeekdaysKeepsWeekday() {
        XCTAssertEqual(next(d(2026, 12, 2), d(2026, 11, 30, 9), .weekly), d(2026, 12, 7, 9))  // Monday
    }

    func testWeeklyWeekdays() {
        let r = RecurrenceRule(unit: .week, weekdays: [2, 5])  // Mon, Thu
        let anchor = d(2026, 11, 30, 9)  // Monday
        XCTAssertEqual(next(d(2026, 11, 30, 10), anchor, r), d(2026, 12, 3, 9))
        XCTAssertEqual(next(d(2026, 12, 3, 10), anchor, r), d(2026, 12, 7, 9))
    }

    func testBiweeklyWeekdaysSkipsAlternateWeeks() {
        let r = RecurrenceRule(unit: .week, interval: 2, weekdays: [2, 5])
        let anchor = d(2026, 11, 30, 9)
        XCTAssertEqual(next(d(2026, 12, 3, 10), anchor, r), d(2026, 12, 14, 9))
        XCTAssertEqual(next(d(2026, 12, 14, 10), anchor, r), d(2026, 12, 17, 9))
    }

    func testMonthlyClampsAndDoesNotDrift() {
        let anchor = d(2026, 1, 31, 9)
        XCTAssertEqual(next(d(2026, 2, 1), anchor, .monthly), d(2026, 2, 28, 9))
        XCTAssertEqual(next(d(2026, 3, 1), anchor, .monthly), d(2026, 3, 31, 9))
        XCTAssertEqual(next(d(2026, 4, 1), anchor, .monthly), d(2026, 4, 30, 9))
    }

    func testDaylightSavingKeepsWallClockTime() {
        // US spring-forward 2026-03-08, fall-back 2026-11-01.
        XCTAssertEqual(next(d(2026, 3, 7, 10), d(2026, 3, 7, 9), .daily), d(2026, 3, 8, 9))
        XCTAssertEqual(cal.component(.hour, from: next(d(2026, 3, 8, 10), d(2026, 3, 7, 9), .daily)!), 9)
        XCTAssertEqual(next(d(2026, 10, 31, 10), d(2026, 10, 31, 9), .daily), d(2026, 11, 1, 9))
        let r = RecurrenceRule(unit: .week, weekdays: [1])  // Sundays across fall-back
        XCTAssertEqual(next(d(2026, 10, 25, 10), d(2026, 10, 18, 9), r), d(2026, 11, 1, 9))
    }

    func testCompletionSkipsMissedOccurrencesWithoutBacklog() {
        let due = d(2026, 11, 1, 9)  // a month overdue, daily
        let now = d(2026, 12, 1, 12)
        let n = RecurrenceEngine.dueAfterCompletion(due: due, hasTime: true, now: now, rule: .daily, calendar: cal)
        XCTAssertEqual(n, d(2026, 12, 2, 9))
    }

    func testCompletingEarlyAdvancesPastCurrentDue() {
        let due = d(2026, 12, 10, 9)
        let n = RecurrenceEngine.dueAfterCompletion(due: due, hasTime: true, now: d(2026, 12, 1, 12), rule: .weekly, calendar: cal)
        XCTAssertEqual(n, d(2026, 12, 17, 9))
    }

    func testDateOnlyDueCompletedTodayAdvancesToTomorrow() {
        let n = RecurrenceEngine.dueAfterCompletion(due: d(2026, 12, 1), hasTime: false, now: d(2026, 12, 1, 14), rule: .daily, calendar: cal)
        XCTAssertEqual(n, d(2026, 12, 2))
        let late = RecurrenceEngine.dueAfterCompletion(due: d(2026, 11, 28), hasTime: false, now: d(2026, 12, 1, 14), rule: .daily, calendar: cal)
        XCTAssertEqual(late, d(2026, 12, 2))
    }

    func testFirstDueHonoursWeekdays() {
        let r = RecurrenceRule(unit: .week, weekdays: [6])  // Friday
        XCTAssertEqual(RecurrenceEngine.firstDue(rule: r, now: d(2026, 12, 1, 10), calendar: cal), d(2026, 12, 4))
        XCTAssertEqual(RecurrenceEngine.firstDue(rule: .weekly, now: d(2026, 12, 1, 10), calendar: cal), d(2026, 12, 1))
    }
}
