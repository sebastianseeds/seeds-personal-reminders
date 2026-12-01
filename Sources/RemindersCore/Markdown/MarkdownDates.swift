import Foundation

/// Parses/formats the date syntax used in Markdown metadata: `YYYY-MM-DD` or `YYYY-MM-DD HH:mm` (local time).
public struct MarkdownDates: Sendable {
    public var calendar: Calendar
    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func parse(_ text: String) -> (date: Date, hasTime: Bool)? {
        let s = text.trimmingCharacters(in: .whitespaces)
        let parts = s.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "T" })
        guard let datePart = parts.first else { return nil }
        let d = datePart.split(separator: "-", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard d.count == 3, datePart.split(separator: "-", omittingEmptySubsequences: false).count == 3 else { return nil }
        var comps = DateComponents(year: d[0], month: d[1], day: d[2])
        var hasTime = false
        if parts.count == 2 {
            guard let (h, m) = parseTime(String(parts[1])) else { return nil }
            comps.hour = h; comps.minute = m; hasTime = true
        }
        guard let date = calendar.date(from: comps) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == d[0], back.month == d[1], back.day == d[2] else { return nil }  // rejects 2026-02-30
        return (date, hasTime)
    }

    public func parseTime(_ text: String) -> (Int, Int)? {
        let t = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard t.count == 2 || t.count == 3, let h = Int(t[0]), let m = Int(t[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return (h, m)
    }

    public func format(_ date: Date, hasTime: Bool) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return hasTime ? day + String(format: " %02d:%02d", c.hour ?? 0, c.minute ?? 0) : day
    }
}

extension RecurrenceRule {
    public static let weekdayNames: [(name: String, number: Int)] = [
        ("mon", 2), ("tue", 3), ("wed", 4), ("thu", 5), ("fri", 6), ("sat", 7), ("sun", 1),
    ]  // Monday-first for display

    public struct ParseError: Error, Equatable { public var message: String }

    /// Parses `daily`, `weekly`, `monthly`, `yearly`, `weekly on mon,thu`, `every 3 days`, `every 2 weeks on tue`.
    public init(markdown text: String) throws {
        let s = text.lowercased().trimmingCharacters(in: .whitespaces)
        var head = s
        var dayPart: String?
        if let r = s.range(of: " on ") { head = String(s[..<r.lowerBound]); dayPart = String(s[r.upperBound...]) }
        let words = head.split(separator: " ").map(String.init)
        var unit: Unit?
        var interval = 1
        func unitFrom(_ w: String) -> Unit? {
            switch w {
            case "day", "days", "daily": return .day
            case "week", "weeks", "weekly": return .week
            case "month", "months", "monthly": return .month
            case "year", "years", "yearly", "annually": return .year
            default: return nil
            }
        }
        if words.count == 1 { unit = unitFrom(words[0]) }
        else if words.count == 2, words[0] == "every" { unit = unitFrom(words[1]) }
        else if words.count == 3, words[0] == "every", let n = Int(words[1]), n >= 1 { interval = n; unit = unitFrom(words[2]) }
        guard let unit else {
            throw ParseError(message: "Unrecognized repeat rule '\(text)'. Use daily, weekly, monthly, yearly, 'weekly on mon,thu' or 'every 3 days'.")
        }
        var days: [Int] = []
        if let dayPart {
            guard unit == .week else { throw ParseError(message: "Weekdays can only be used with weekly repeats ('\(text)').") }
            for token in dayPart.split(whereSeparator: { $0 == "," || $0 == " " }) where token != "and" {
                guard let n = Self.weekdayNames.first(where: { token.hasPrefix($0.name) })?.number else {
                    throw ParseError(message: "Unknown weekday '\(token)' in repeat rule '\(text)'.")
                }
                days.append(n)
            }
            if days.isEmpty { throw ParseError(message: "Missing weekdays after 'on' in '\(text)'.") }
        }
        self.init(unit: unit, interval: interval, weekdays: days)
    }

    public var markdown: String {
        var s: String
        if interval == 1 {
            s = switch unit { case .day: "daily"; case .week: "weekly"; case .month: "monthly"; case .year: "yearly" }
        } else {
            s = "every \(interval) \(unit.rawValue)s"
        }
        if unit == .week, !weekdays.isEmpty {
            let names = Self.weekdayNames.filter { weekdays.contains($0.number) }.map(\.name)
            s += " on " + names.joined(separator: ",")
        }
        return s
    }

    /// Human-readable summary for the UI.
    public var summary: String {
        let base: String
        if interval == 1 {
            base = switch unit { case .day: "Daily"; case .week: "Weekly"; case .month: "Monthly"; case .year: "Yearly" }
        } else { base = "Every \(interval) \(unit.rawValue)s" }
        guard unit == .week, !weekdays.isEmpty else { return base }
        return base + " on " + Self.weekdayNames.filter { weekdays.contains($0.number) }.map { $0.name.capitalized }.joined(separator: ", ")
    }
}

extension NotificationSchedule {
    public init(markdown text: String) throws {
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard let first = words.first else { throw RecurrenceRule.ParseError(message: "Empty notify value.") }
        let nudge: Nudge
        switch first {
        case "on", "once", "yes", "true": nudge = .none
        case "daily": nudge = .daily
        case "weekly": nudge = .weekly
        default:
            throw RecurrenceRule.ParseError(message: "Unrecognized notify value '\(text)'. Use on, daily or weekly, optionally followed by HH:mm.")
        }
        var h = 9, m = 0
        if words.count == 2 {
            guard let t = MarkdownDates().parseTime(words[1]) else {
                throw RecurrenceRule.ParseError(message: "Invalid notify time '\(words[1])'; use HH:mm.")
            }
            (h, m) = t
        } else if words.count > 2 {
            throw RecurrenceRule.ParseError(message: "Unrecognized notify value '\(text)'.")
        }
        self.init(nudge: nudge, hour: h, minute: m)
    }

    public var markdown: String {
        var s = nudge == .none ? "on" : nudge.rawValue
        if hour != 9 || minute != 0 { s += String(format: " %02d:%02d", hour, minute) }
        return s
    }
}
