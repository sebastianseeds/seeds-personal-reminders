import RemindersCore
import SwiftUI

/// Sets a reminder (date, time, optional repeat-until-done) on several tasks at once.
struct NotifySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss
    let request: NotifyRequest

    @State private var date = Date()
    @State private var time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var nudge: NotificationSchedule.Nudge = .daily
    @State private var keepExisting = true

    var body: some View {
        let n = request.taskIDs.compactMap { model.task($0) }.filter { !$0.isCompleted }.count
        Form {
            Section("Remind me about \(n) task\(n == 1 ? "" : "s")") {
                DatePicker("Date", selection: $date, displayedComponents: .date)
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                Picker("Keep reminding", selection: $nudge) {
                    ForEach(NotificationSchedule.Nudge.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Keep existing due dates", isOn: $keepExisting)
                Text("Reminders repeat until each task is completed. Recurring tasks are reminded only when due.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Set Reminder") {
                    let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                    model.setReminder(request.taskIDs, date: date, hour: c.hour ?? 9, minute: c.minute ?? 0,
                                      nudge: nudge, keepExistingDue: keepExisting)
                    Task { await ui.notifications.ensureAuthorization(); ui.notifications.scheduleReconcile(model.db, calendar: model.calendar) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(n == 0)
            }
        }
        .formStyle(.grouped)
        .frame(width: 400)
        .padding(.bottom, 8)
    }
}
