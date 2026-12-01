import Foundation

public enum Priority: Int, Codable, CaseIterable, Sendable, Comparable {
    case none = 0, low, medium, high
    public static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
    public var label: String {
        switch self { case .none: "None"; case .low: "Low"; case .medium: "Medium"; case .high: "High" }
    }
}

/// How a task repeats as an *activity* (distinct from notification nudges).
/// `weekdays` use `Calendar` numbering (1 = Sunday ... 7 = Saturday) and apply to `.week` only.
public struct RecurrenceRule: Codable, Equatable, Hashable, Sendable {
    public enum Unit: String, Codable, CaseIterable, Sendable { case day, week, month, year }
    public var unit: Unit
    public var interval: Int
    public var weekdays: [Int]

    public init(unit: Unit, interval: Int = 1, weekdays: [Int] = []) {
        self.unit = unit
        self.interval = max(1, interval)
        self.weekdays = unit == .week ? Array(Set(weekdays.filter { (1...7).contains($0) })).sorted() : []
    }
    public static let daily = RecurrenceRule(unit: .day)
    public static let weekly = RecurrenceRule(unit: .week)
    public static let monthly = RecurrenceRule(unit: .month)
}

/// Notification configuration for a task. The notification fires at the task's due date/time
/// (or `hour:minute` when the due date has no time). `nudge` optionally repeats it until completion
/// (only meaningful for one-time tasks).
public struct NotificationSchedule: Codable, Equatable, Hashable, Sendable {
    public enum Nudge: String, Codable, CaseIterable, Sendable {
        case none, daily, weekly
        public var label: String { switch self { case .none: "Never"; case .daily: "Daily"; case .weekly: "Weekly" } }
    }
    public var nudge: Nudge
    public var hour: Int
    public var minute: Int
    public init(nudge: Nudge = .none, hour: Int = 9, minute: Int = 0) {
        self.nudge = nudge; self.hour = hour; self.minute = minute
    }
}

public struct TaskList: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id; self.name = name; self.createdAt = createdAt
    }
}

public struct TaskCategory: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var listID: UUID
    public var name: String
    public init(id: UUID = UUID(), listID: UUID, name: String) {
        self.id = id; self.listID = listID; self.name = name
    }
}

public struct TaskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var listID: UUID
    public var categoryID: UUID?
    public var title: String
    public var notes: String
    public var isCompleted: Bool
    public var completedAt: Date?
    public var due: Date?
    public var dueHasTime: Bool
    public var priority: Priority
    public var recurrence: RecurrenceRule?
    public var notification: NotificationSchedule?
    public var createdAt: Date

    public init(id: UUID = UUID(), listID: UUID, categoryID: UUID? = nil, title: String, notes: String = "",
                isCompleted: Bool = false, completedAt: Date? = nil, due: Date? = nil, dueHasTime: Bool = false,
                priority: Priority = .none, recurrence: RecurrenceRule? = nil,
                notification: NotificationSchedule? = nil, createdAt: Date = Date()) {
        self.id = id; self.listID = listID; self.categoryID = categoryID; self.title = title
        self.notes = notes; self.isCompleted = isCompleted; self.completedAt = completedAt
        self.due = due; self.dueHasTime = dueHasTime; self.priority = priority
        self.recurrence = recurrence; self.notification = notification; self.createdAt = createdAt
    }
}

/// One entry per completion event (including each completion of a recurring task).
public struct CompletionRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var taskID: UUID
    public var listID: UUID
    public var taskTitle: String
    public var completedAt: Date
    public var dueDate: Date?
    public init(id: UUID = UUID(), taskID: UUID, listID: UUID, taskTitle: String, completedAt: Date, dueDate: Date? = nil) {
        self.id = id; self.taskID = taskID; self.listID = listID; self.taskTitle = taskTitle
        self.completedAt = completedAt; self.dueDate = dueDate
    }
}

/// Weekly "review this list" notification, independent of task recurrence.
public struct WeeklyReview: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var listID: UUID
    public var weekday: Int   // Calendar numbering, 1 = Sunday
    public var hour: Int
    public var minute: Int
    public var isEnabled: Bool
    public init(id: UUID = UUID(), listID: UUID, weekday: Int = 1, hour: Int = 9, minute: Int = 0, isEnabled: Bool = true) {
        self.id = id; self.listID = listID; self.weekday = weekday; self.hour = hour; self.minute = minute
        self.isEnabled = isEnabled
    }
}

/// The complete persisted document.
public struct Database: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var lists: [TaskList]
    public var categories: [TaskCategory]
    public var tasks: [TaskItem]
    public var completions: [CompletionRecord]
    public var reviews: [WeeklyReview]

    public init(lists: [TaskList] = [], categories: [TaskCategory] = [], tasks: [TaskItem] = [],
                completions: [CompletionRecord] = [], reviews: [WeeklyReview] = []) {
        self.schemaVersion = Database.currentSchemaVersion
        self.lists = lists; self.categories = categories; self.tasks = tasks
        self.completions = completions; self.reviews = reviews
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        lists = try c.decodeIfPresent([TaskList].self, forKey: .lists) ?? []
        categories = try c.decodeIfPresent([TaskCategory].self, forKey: .categories) ?? []
        tasks = try c.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        completions = try c.decodeIfPresent([CompletionRecord].self, forKey: .completions) ?? []
        reviews = try c.decodeIfPresent([WeeklyReview].self, forKey: .reviews) ?? []
    }

    public func list(_ id: UUID) -> TaskList? { lists.first { $0.id == id } }
    public func task(_ id: UUID) -> TaskItem? { tasks.first { $0.id == id } }
    public func categories(in listID: UUID) -> [TaskCategory] { categories.filter { $0.listID == listID } }
    public func tasks(in listID: UUID, category: UUID?) -> [TaskItem] {
        tasks.filter { $0.listID == listID && $0.categoryID == category }
    }
}
