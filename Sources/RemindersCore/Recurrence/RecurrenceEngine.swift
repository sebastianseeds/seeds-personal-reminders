import Foundation

/// Pure recurrence calculations. All arithmetic uses `Calendar`, so wall-clock times are preserved across DST.
public enum RecurrenceEngine {
    private static func component(_ u: RecurrenceRule.Unit) -> Calendar.Component {
        switch u { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year }
    }

    /// First occurrence strictly after `reference` in the series generated from `anchor`.
    /// Occurrences are `anchor + k * interval` units (k >= 0), or, for weekly rules with weekdays,
    /// every selected weekday in weeks that are a multiple of `interval` away from the anchor's week.
    public static func nextOccurrence(after reference: Date, anchor: Date, rule: RecurrenceRule,
                                      calendar: Calendar) -> Date? {
        let interval = max(1, rule.interval)
        if rule.unit == .week, !rule.weekdays.isEmpty {
            return nextWeekdayOccurrence(after: reference, anchor: anchor, rule: rule, interval: interval, calendar: calendar)
        }
        if anchor > reference { return anchor }
        let comp = component(rule.unit)
        let elapsed = calendar.dateComponents([comp], from: anchor, to: reference).value(for: comp) ?? 0
        var k = max(1, elapsed / interval - 1)
        for _ in 0..<100_000 {
            guard let d = calendar.date(byAdding: comp, value: k * interval, to: anchor) else { return nil }
            if d > reference { return d }
            k += 1
        }
        return nil
    }

    private static func nextWeekdayOccurrence(after reference: Date, anchor: Date, rule: RecurrenceRule,
                                              interval: Int, calendar: Calendar) -> Date? {
        let time = calendar.dateComponents([.hour, .minute, .second], from: anchor)
        guard let anchorWeek = calendar.dateInterval(of: .weekOfYear, for: anchor)?.start else { return nil }
        var day = calendar.startOfDay(for: max(anchor, reference))
        for _ in 0..<(7 * interval + 14) {
            defer { day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400) }
            guard rule.weekdays.contains(calendar.component(.weekday, from: day)),
                  let candidate = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                                second: time.second ?? 0, of: day),
                  candidate > reference, candidate >= anchor,
                  let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start else { continue }
            let weeks = (calendar.dateComponents([.day], from: anchorWeek, to: week).day ?? 0) / 7
            if weeks >= 0, weeks % interval == 0 { return candidate }
        }
        return nil
    }

    /// First occurrence on/after the start of `today` (used to give an imported recurring task a first due date).
    public static func firstDue(rule: RecurrenceRule, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        guard rule.unit == .week, !rule.weekdays.isEmpty else { return today }
        let justBefore = today.addingTimeInterval(-1)
        return nextOccurrence(after: justBefore, anchor: today, rule: rule, calendar: calendar) ?? today
    }

    /// The new due date after a recurring task is completed. Skips every occurrence that is already
    /// in the past, so overdue occurrences never pile up.
    public static func dueAfterCompletion(due: Date?, hasTime: Bool, now: Date, rule: RecurrenceRule,
                                          calendar: Calendar) -> Date {
        let anchor = due ?? (hasTime ? now : calendar.startOfDay(for: now))
        let floor = hasTime ? now : calendar.startOfDay(for: now)
        let reference = max(floor, anchor)
        return nextOccurrence(after: reference, anchor: anchor, rule: rule, calendar: calendar) ?? reference
    }
}
