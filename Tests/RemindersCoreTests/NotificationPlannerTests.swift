import XCTest
@testable import RemindersCore

final class NotificationPlannerTests: XCTestCase {
    let cal = TestEnv.calendar()
    let now = TestEnv.date(2026, 12, 1, 10, 0)

    func db(_ configure: (inout TaskItem) -> Void) -> (Database, TaskItem) {
        let l = TaskList(name: "Personal Admin")
        var t = TaskItem(listID: l.id, title: "Task")
        configure(&t)
        return (Database(lists: [l], tasks: [t]), t)
    }

    func testNoNotificationWithoutConfigOrWhenCompleted() {
        XCTAssertTrue(NotificationPlanner.plan(db { $0.due = TestEnv.date(2026, 12, 5) }.0, now: now, calendar: cal).isEmpty)
        let (d, _) = db { $0.due = TestEnv.date(2026, 12, 5); $0.notification = NotificationSchedule(); $0.isCompleted = true }
        XCTAssertTrue(NotificationPlanner.plan(d, now: now, calendar: cal).isEmpty)
    }

    func testOneShotUsesDueTimeOrDefaultHour() {
        let (d, _) = db { $0.due = TestEnv.date(2026, 12, 5); $0.notification = NotificationSchedule(hour: 8, minute: 30) }
        let p = NotificationPlanner.plan(d, now: now, calendar: cal)
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p[0].components, DateComponents(year: 2026, month: 12, day: 5, hour: 8, minute: 30))
        XCTAssertFalse(p[0].repeats)
    }

    func testPastDueWithoutNudgeSchedulesNothing() {
        let (d, _) = db { $0.due = TestEnv.date(2026, 11, 1, 9); $0.dueHasTime = true; $0.notification = NotificationSchedule() }
        XCTAssertTrue(NotificationPlanner.plan(d, now: now, calendar: cal).isEmpty)
    }

    func testOverdueDailyNudgeUsesSingleRepeatingTrigger() {
        let (d, t) = db { $0.due = TestEnv.date(2026, 11, 1, 9, 30); $0.dueHasTime = true; $0.notification = NotificationSchedule(nudge: .daily) }
        let p = NotificationPlanner.plan(d, now: now, calendar: cal)
        XCTAssertEqual(p.count, 1, "repeated notifications must not multiply")
        XCTAssertTrue(p[0].repeats)
        XCTAssertEqual(p[0].components, DateComponents(hour: 9, minute: 30))
        XCTAssertTrue(p[0].id.contains(t.id.uuidString))
    }

    func testOverdueWeeklyNudgeIncludesWeekday() {
        let (d, _) = db { $0.due = TestEnv.date(2026, 11, 2, 9); $0.dueHasTime = true; $0.notification = NotificationSchedule(nudge: .weekly) }  // Monday
        XCTAssertEqual(NotificationPlanner.plan(d, now: now, calendar: cal)[0].components, DateComponents(hour: 9, minute: 0, weekday: 2))
    }

    func testFutureNudgeIsBoundedFollowUps() {
        let (d, _) = db { $0.due = TestEnv.date(2026, 12, 5, 9); $0.dueHasTime = true; $0.notification = NotificationSchedule(nudge: .daily) }
        let p = NotificationPlanner.plan(d, now: now, calendar: cal)
        XCTAssertEqual(p.count, 1 + NotificationPlanner.dailyFollowUps)
        XCTAssertEqual(Set(p.map(\.id)).count, p.count)
    }

    func testRecurringTaskSchedulesOnlyNextOccurrence() {
        let (d, _) = db { $0.due = TestEnv.date(2026, 12, 2, 9); $0.dueHasTime = true; $0.recurrence = .daily; $0.notification = NotificationSchedule(nudge: .daily) }
        XCTAssertEqual(NotificationPlanner.plan(d, now: now, calendar: cal).count, 1)
    }

    func testWeeklyReview() {
        var (d, _) = db { _ in }
        d.reviews = [WeeklyReview(listID: d.lists[0].id, weekday: 1, hour: 9, minute: 0),
                     WeeklyReview(listID: d.lists[0].id, weekday: 3, isEnabled: false),
                     WeeklyReview(listID: UUID())]
        let p = NotificationPlanner.plan(d, now: now, calendar: cal)
        XCTAssertEqual(p.count, 1)
        XCTAssertTrue(p[0].repeats)
        XCTAssertEqual(p[0].components, DateComponents(hour: 9, minute: 0, weekday: 1))
        XCTAssertTrue(p[0].title.contains("Personal Admin"))
    }

    func testRequestCountIsCapped() {
        let l = TaskList(name: "L")
        let tasks = (0..<100).map { TaskItem(listID: l.id, title: "t\($0)", due: TestEnv.date(2026, 12, 5), notification: NotificationSchedule()) }
        XCTAssertEqual(NotificationPlanner.plan(Database(lists: [l], tasks: tasks), now: now, calendar: cal).count, NotificationPlanner.maxRequests)
    }
}
