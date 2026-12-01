import Foundation

public struct Diagnostic: Equatable, Sendable, Identifiable {
    public enum Severity: String, Sendable { case info, warning }
    public var line: Int
    public var severity: Severity
    public var message: String
    public var id: String { "\(line)|\(severity.rawValue)|\(message)" }
    public init(line: Int, severity: Severity, message: String) {
        self.line = line; self.severity = severity; self.message = message
    }
}

public struct ParsedTask: Equatable, Sendable {
    public var title: String
    public var isCompleted: Bool
    public var notes: String = ""
    public var due: Date?
    public var dueHasTime = false
    public var recurrence: RecurrenceRule?
    public var priority: Priority = .none
    public var notification: NotificationSchedule?
    public var completedAt: Date?
    public var line: Int
}

public struct ParsedCategory: Equatable, Sendable {
    public var name: String?          // nil = tasks that appeared before any `##` heading
    public var tasks: [ParsedTask] = []
}

public struct ParsedList: Equatable, Sendable {
    public var name: String?          // nil = tasks that appeared before any `#` heading
    public var categories: [ParsedCategory] = []
}

public struct ParsedDocument: Equatable, Sendable {
    public var lists: [ParsedList] = []
    public var diagnostics: [Diagnostic] = []
    public var taskCount: Int { lists.reduce(0) { $0 + $1.categories.reduce(0) { $0 + $1.tasks.count } } }
    public var hasWarnings: Bool { diagnostics.contains { $0.severity == .warning } }
}

/// Lenient Markdown parser. It never throws and never drops content: anything it cannot
/// interpret is kept (as a task or as notes) and reported through `diagnostics`.
public struct MarkdownParser: Sendable {
    public static let metadataKeys: Set<String> = ["due", "repeat", "priority", "notify", "notes", "done"]
    public var calendar: Calendar
    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func parse(_ text: String) -> ParsedDocument {
        let dates = MarkdownDates(calendar: calendar)
        var lists: [ParsedList] = []
        var diags: [Diagnostic] = []
        var current: (l: Int, c: Int, t: Int, indent: Int)?
        var seenKeys = Set<String>()

        func warn(_ line: Int, _ msg: String) { diags.append(Diagnostic(line: line, severity: .warning, message: msg)) }
        func info(_ line: Int, _ msg: String) { diags.append(Diagnostic(line: line, severity: .info, message: msg)) }

        func addTask(_ title: String, done: Bool, line: Int, indent: Int) {
            if lists.isEmpty { lists.append(ParsedList(name: nil)) }
            let l = lists.count - 1
            if lists[l].categories.isEmpty { lists[l].categories.append(ParsedCategory(name: nil)) }
            let c = lists[l].categories.count - 1
            lists[l].categories[c].tasks.append(ParsedTask(title: title, isCompleted: done, line: line))
            current = (l, c, lists[l].categories[c].tasks.count - 1, indent)
            seenKeys = []
        }
        func modify(_ body: (inout ParsedTask) -> Void) {
            guard let cur = current else { return }
            body(&lists[cur.l].categories[cur.c].tasks[cur.t])
        }
        func appendNote(_ s: String) {
            modify { $0.notes = $0.notes.isEmpty ? s : $0.notes + "\n" + s }
        }

        func applyMetadata(key: String, value: String, raw: String, line: Int) {
            if seenKeys.contains(key) && key != "notes" {
                warn(line, "Duplicate '\(key)' metadata; the later value wins and the earlier one is overwritten.")
            }
            seenKeys.insert(key)
            func invalid(_ why: String) {
                warn(line, "\(why) The line was kept in the task's notes.")
                appendNote(raw)
            }
            switch key {
            case "notes":
                if !value.isEmpty { appendNote(value) }
            case "due":
                if let d = dates.parse(value) { modify { $0.due = d.date; $0.dueHasTime = d.hasTime } }
                else { invalid("Invalid due date '\(value)' (expected YYYY-MM-DD or YYYY-MM-DD HH:mm).") }
            case "done":
                if let d = dates.parse(value) { modify { $0.completedAt = d.date } }
                else { invalid("Invalid done date '\(value)' (expected YYYY-MM-DD or YYYY-MM-DD HH:mm).") }
            case "repeat":
                do { let r = try RecurrenceRule(markdown: value); modify { $0.recurrence = r } }
                catch let e as RecurrenceRule.ParseError { invalid(e.message) }
                catch { invalid("Invalid repeat rule.") }
            case "priority":
                switch value.lowercased() {
                case "high", "h": modify { $0.priority = .high }
                case "medium", "med", "m": modify { $0.priority = .medium }
                case "low", "l": modify { $0.priority = .low }
                case "none", "": modify { $0.priority = .none }
                default: invalid("Invalid priority '\(value)' (use high, medium, low or none).")
                }
            case "notify":
                if ["off", "none", "no", "false"].contains(value.lowercased()) { break }
                do { let n = try NotificationSchedule(markdown: value); modify { $0.notification = n } }
                catch let e as RecurrenceRule.ParseError { invalid(e.message) }
                catch { invalid("Invalid notify value.") }
            default: break
            }
        }

        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)

        for (i, rawLine) in rawLines.enumerated() {
            let n = i + 1
            var line = String(rawLine)
            // Expand leading tabs.
            var lead = ""
            while let f = line.first, f == "\t" || f == " " { lead.append(f == "\t" ? "    " : " "); line.removeFirst() }
            let indent = lead.count
            let content = line.trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }

            // Headings (column 0 only).
            if indent == 0, content.hasPrefix("#") {
                let hashes = content.prefix { $0 == "#" }.count
                let rest = content.dropFirst(hashes)
                if hashes <= 6, rest.isEmpty || rest.first == " " {
                    var name = rest.trimmingCharacters(in: .whitespaces)
                    while name.hasSuffix("#") { name.removeLast(); name = name.trimmingCharacters(in: .whitespaces) }
                    if name.isEmpty { warn(n, "Empty heading ignored."); continue }
                    switch hashes {
                    case 1:
                        lists.append(ParsedList(name: name)); current = nil
                    case 2:
                        if lists.isEmpty { lists.append(ParsedList(name: nil)) }
                        lists[lists.count - 1].categories.append(ParsedCategory(name: name)); current = nil
                    default:
                        warn(n, "Heading level \(hashes) is not supported (only # lists and ## categories); imported as a task.")
                        addTask(name, done: false, line: n, indent: 0)
                    }
                    continue
                }
            }

            let isChild = current != nil && indent > current!.indent
            let bullet = Self.bulletContent(content)

            // Task lines
            if !isChild {
                if let b = bullet {
                    if let cb = Self.checkbox(b) {
                        if cb.title.isEmpty { warn(n, "Empty checkbox ignored."); continue }
                        addTask(cb.title, done: cb.done, line: n, indent: indent)
                    } else {
                        info(n, "List item without a checkbox was imported as an unchecked task.")
                        addTask(b, done: false, line: n, indent: indent)
                    }
                } else {
                    warn(n, "Plain text outside a task was imported as a task.")
                    addTask(content, done: false, line: n, indent: indent)
                }
                continue
            }

            // Child lines: metadata or notes.
            if let b = bullet {
                if Self.checkbox(b) != nil {
                    info(n, "Nested checkbox is not supported as a subtask; kept in the parent task's notes.")
                    appendNote(content)
                } else if let (key, value) = Self.keyValue(b) {
                    if Self.metadataKeys.contains(key) {
                        applyMetadata(key: key, value: value, raw: b, line: n)
                    } else {
                        info(n, "Unknown metadata key '\(key)'; kept in the task's notes.")
                        appendNote(b)
                    }
                } else {
                    appendNote(b)
                }
            } else {
                appendNote(content)
            }
        }

        // Post-checks
        for l in lists { for c in l.categories { for t in c.tasks {
            if t.notification != nil && t.due == nil {
                warn(t.line, "'\(t.title)' has a notify setting but no due date; no notification will fire until a due date is set.")
            }
            if let _ = t.completedAt, !t.isCompleted {
                warn(t.line, "'\(t.title)' has a done date but is unchecked; the done date is ignored.")
            }
        } } }
        return ParsedDocument(lists: lists, diagnostics: diags)
    }

    // MARK: helpers

    static func bulletContent(_ s: String) -> String? {
        guard let f = s.first else { return nil }
        if "-*+".contains(f) {
            let rest = s.dropFirst()
            guard rest.first == " " else { return nil }
            return rest.trimmingCharacters(in: .whitespaces)
        }
        // numbered: "1. x" or "1) x"
        let digits = s.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let rest = s.dropFirst(digits.count)
            if let m = rest.first, m == "." || m == ")", rest.dropFirst().first == " " {
                return rest.dropFirst().trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func checkbox(_ s: String) -> (done: Bool, title: String)? {
        guard s.count >= 3 else { return nil }
        let chars = Array(s)
        guard chars[0] == "[", chars[2] == "]", " xX".contains(chars[1]) else { return nil }
        if chars.count > 3, chars[3] != " " { return nil }
        let title = String(chars.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        return (chars[1] != " ", title)
    }

    static func keyValue(_ s: String) -> (String, String)? {
        guard let idx = s.firstIndex(of: ":") else { return nil }
        let key = s[..<idx].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter }) else { return nil }
        return (key.lowercased(), s[s.index(after: idx)...].trimmingCharacters(in: .whitespaces))
    }
}
