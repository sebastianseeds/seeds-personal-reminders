import RemindersCore
import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui

    var body: some View {
        let ids = ui.taskSelection.filter { model.task($0) != nil }
        if ids.count == 1, let id = ids.first {
            TaskEditor(id: id)
        } else if ids.count > 1 {
            Form {
                Section("\(ids.count) tasks selected") {
                    Menu("Priority") { ForEach(Priority.allCases, id: \.self) { p in Button(p.label) { model.setPriority(ids, p) } } }
                    Button("Set Reminder…") { ui.notifyRequest = NotifyRequest(taskIDs: ids) }
                    Button("Complete All") { for id in ids { model.toggleComplete(id) } }
                    Button("Delete All", role: .destructive) { model.deleteTasks(ids); ui.taskSelection = [] }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No Task Selected", systemImage: "info.circle", description: Text("Select a task to edit its details."))
        }
    }
}

private struct TaskEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let id: UUID

    private var task: TaskItem { model.task(id) ?? TaskItem(listID: UUID(), title: "") }
    private var cal: Calendar { model.calendar }

    private func bind<V>(_ kp: WritableKeyPath<TaskItem, V>) -> Binding<V> {
        Binding(get: { task[keyPath: kp] }, set: { v in model.updateTask(id) { $0[keyPath: kp] = v } })
    }

    private var hasDue: Binding<Bool> {
        Binding(get: { task.due != nil }, set: { on in
            model.updateTask(id) { t in
                if on { t.due = cal.startOfDay(for: model.clock()); t.dueHasTime = false }
                else { t.due = nil; t.dueHasTime = false; t.notification = nil; t.recurrence = nil }
            }
        })
    }

    private var dueDate: Binding<Date> {
        Binding(get: { task.due ?? model.clock() }, set: { d in
            model.updateTask(id) { $0.due = $0.dueHasTime ? d : cal.startOfDay(for: d) }
        })
    }

    private var hasTime: Binding<Bool> {
        Binding(get: { task.dueHasTime }, set: { on in
            model.updateTask(id) { t in
                guard let d = t.due else { return }
                let day = cal.startOfDay(for: d)
                t.dueHasTime = on
                t.due = on ? (cal.date(bySettingHour: t.notification?.hour ?? 9, minute: t.notification?.minute ?? 0, second: 0, of: day) ?? day) : day
            }
        })
    }

    private var repeats: Binding<Bool> {
        Binding(get: { task.recurrence != nil }, set: { on in
            model.updateTask(id) { t in
                if on {
                    t.recurrence = .weekly
                    if t.due == nil { t.due = cal.startOfDay(for: model.clock()); t.dueHasTime = false }
                    t.notification?.nudge = .none
                } else { t.recurrence = nil }
            }
        })
    }

    private func rule(_ edit: @escaping (inout RecurrenceRule) -> Void) -> Binding<RecurrenceRule> {
        Binding(get: { task.recurrence ?? .weekly }, set: { r in
            model.updateTask(id) { t in var x = r; edit(&x); t.recurrence = RecurrenceRule(unit: x.unit, interval: x.interval, weekdays: x.weekdays) }
        })
    }

    private var notifyOn: Binding<Bool> {
        Binding(get: { task.notification != nil }, set: { on in
            model.updateTask(id) { $0.notification = on ? NotificationSchedule() : nil }
            if on { Task { await ui.notifications.ensureAuthorization() } }
        })
    }

    private var nudge: Binding<NotificationSchedule.Nudge> {
        Binding(get: { task.notification?.nudge ?? .none }, set: { n in model.updateTask(id) { $0.notification?.nudge = n } })
    }

    private var notifyTime: Binding<Date> {
        Binding(get: {
            cal.date(bySettingHour: task.notification?.hour ?? 9, minute: task.notification?.minute ?? 0, second: 0, of: model.clock()) ?? model.clock()
        }, set: { d in
            let c = cal.dateComponents([.hour, .minute], from: d)
            model.updateTask(id) { $0.notification?.hour = c.hour ?? 9; $0.notification?.minute = c.minute ?? 0 }
        })
    }

    var body: some View {
        Form {
            Section {
                TextField("Title", text: bind(\.title), axis: .vertical).font(.headline)
                Picker("Priority", selection: bind(\.priority)) {
                    ForEach(Priority.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Category", selection: Binding(get: { task.categoryID }, set: { model.moveTasks([id], toList: task.listID, category: $0) })) {
                    Text("Uncategorized").tag(UUID?.none)
                    ForEach(model.db.categories(in: task.listID)) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }

            Section("Due") {
                Toggle("Due date", isOn: hasDue)
                if task.due != nil {
                    DatePicker("Date", selection: dueDate, displayedComponents: .date)
                    Toggle("Time", isOn: hasTime)
                    if task.dueHasTime { DatePicker("At", selection: dueDate, displayedComponents: .hourAndMinute) }
                }
            }

            Section {
                Toggle("Repeat task", isOn: repeats)
                if let r = task.recurrence {
                    Stepper("Every \(r.interval) \(r.unit.rawValue)\(r.interval == 1 ? "" : "s")", value: rule { _ in }.interval, in: 1...365)
                    Picker("Unit", selection: rule { _ in }.unit) {
                        ForEach(RecurrenceRule.Unit.allCases, id: \.self) { Text($0.rawValue.capitalized + "s").tag($0) }
                    }
                    if r.unit == .week { weekdayPicker(r) }
                    Text("Completing it records the completion and moves it to the next occurrence.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Recurrence") }

            Section {
                Toggle("Notify at due time", isOn: notifyOn).disabled(task.due == nil)
                if task.notification != nil {
                    if !task.dueHasTime { DatePicker("Time of day", selection: notifyTime, displayedComponents: .hourAndMinute) }
                    if task.recurrence == nil {
                        Picker("Keep reminding", selection: nudge) {
                            ForEach(NotificationSchedule.Nudge.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        Text("Repeats until the task is completed.").font(.caption).foregroundStyle(.secondary)
                    }
                    if ui.notifications.status == .denied {
                        Text("Notifications are turned off for Reminders in System Settings.").font(.caption).foregroundStyle(.orange)
                    }
                } else if task.due == nil {
                    Text("Set a due date to enable notifications.").font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Notification") }

            Section("Notes") {
                TextEditor(text: bind(\.notes)).font(.body).frame(minHeight: 90)
            }

            Section {
                Button("Delete Task", role: .destructive) { model.deleteTasks([id]); ui.taskSelection = [] }
            }
        }
        .formStyle(.grouped)
    }

    private func weekdayPicker(_ r: RecurrenceRule) -> some View {
        HStack(spacing: 4) {
            ForEach(RecurrenceRule.weekdayNames, id: \.number) { d in
                let on = r.weekdays.contains(d.number)
                Button(String(d.name.prefix(1)).uppercased()) {
                    model.updateTask(id) { t in
                        var days = Set(t.recurrence?.weekdays ?? [])
                        if on { days.remove(d.number) } else { days.insert(d.number) }
                        t.recurrence = RecurrenceRule(unit: .week, interval: t.recurrence?.interval ?? 1, weekdays: Array(days))
                    }
                }
                .buttonStyle(.borderedProminent).tint(on ? .accentColor : .gray.opacity(0.4))
                .controlSize(.small).help(d.name.capitalized)
            }
        }
    }
}

extension Binding where Value == RecurrenceRule {
    var interval: Binding<Int> { Binding<Int>(get: { wrappedValue.interval }, set: { var r = wrappedValue; r.interval = $0; wrappedValue = r }) }
    var unit: Binding<RecurrenceRule.Unit> { Binding<RecurrenceRule.Unit>(get: { wrappedValue.unit }, set: { var r = wrappedValue; r.unit = $0; wrappedValue = r }) }
}
