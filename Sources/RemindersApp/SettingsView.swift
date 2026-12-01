import AppKit
import RemindersCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralPane().tabItem { Label("General", systemImage: "gearshape") }
            NotificationsPane().tabItem { Label("Notifications", systemImage: "bell") }
            ReviewsPane().tabItem { Label("Weekly Review", systemImage: "calendar.badge.checkmark") }
            DesktopPane().tabItem { Label("Desktop", systemImage: "rectangle.on.rectangle") }
            DataPane().tabItem { Label("Data", systemImage: "externaldrive") }
        }
        .frame(width: 540, height: 440)
    }
}

private struct NotificationsPane: View {
    @Environment(NotificationService.self) private var service
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Permission") {
                switch service.status {
                case .authorized, .provisional:
                    Label("Notifications are allowed.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .denied:
                    Label("Notifications are blocked for Reminders.", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    Text("Allow them in System Settings → Notifications → Reminders.").font(.callout).foregroundStyle(.secondary)
                    Button("Open System Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                default:
                    Text("Reminders hasn't asked for permission yet.").foregroundStyle(.secondary)
                    Button("Allow Notifications…") {
                        Task { await service.ensureAuthorization(); service.scheduleReconcile(model.db) }
                    }
                }
            }
            Section("Keep reminders on screen until dismissed") {
                Text("macOS banners disappear after a few seconds. To make Personal Reminders notifications stay until you dismiss them, set its alert style to “Alerts” in System Settings → Notifications.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Open Notification Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                }
            }
            Section("How it works") {
                Text("Notifications are scheduled with macOS, so they fire even when Reminders is not running. They are rebuilt whenever you edit tasks and whenever the app is opened, which keeps them correct across time-zone and daylight-saving changes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await service.refreshStatus() }
    }
}

private struct ReviewsPane: View {
    @Environment(AppModel.self) private var model
    @Environment(NotificationService.self) private var service

    var body: some View {
        Form {
            Section {
                ForEach(model.db.reviews) { r in ReviewRow(review: r) }
                if model.db.reviews.isEmpty {
                    Text("No weekly reviews yet. For example: every Sunday at 9:00, review Personal Admin.").font(.callout).foregroundStyle(.secondary)
                }
                Menu("Add Weekly Review") {
                    ForEach(model.db.lists) { l in
                        Button(l.name) {
                            model.addReview(listID: l.id)
                            Task { await service.ensureAuthorization(); service.scheduleReconcile(model.db) }
                        }
                    }
                }.disabled(model.db.lists.isEmpty)
            } footer: {
                Text("A weekly notification prompting you to review all outstanding tasks in a list. Independent of task recurrence.")
            }
        }.formStyle(.grouped)
    }
}

private struct ReviewRow: View {
    @Environment(AppModel.self) private var model
    let review: WeeklyReview

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: review.hour, minute: review.minute, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    model.updateReview(review.id) { $0.hour = c.hour ?? 9; $0.minute = c.minute ?? 0 }
                })
    }

    var body: some View {
        HStack {
            Toggle("", isOn: Binding(get: { review.isEnabled }, set: { v in model.updateReview(review.id) { $0.isEnabled = v } })).labelsHidden()
            Picker("List", selection: Binding(get: { review.listID }, set: { v in model.updateReview(review.id) { $0.listID = v } })) {
                ForEach(model.db.lists) { Text($0.name).tag($0.id) }
            }.labelsHidden().frame(maxWidth: 150)
            Picker("Day", selection: Binding(get: { review.weekday }, set: { v in model.updateReview(review.id) { $0.weekday = v } })) {
                ForEach(Calendar.current.weekdaySymbols.indices, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0 + 1) }
            }.labelsHidden().frame(maxWidth: 120)
            DatePicker("Time", selection: time, displayedComponents: .hourAndMinute).labelsHidden()
            Spacer()
            Button { model.deleteReview(review.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
        }
    }
}

private struct DataPane: View {
    @Environment(UIState.self) private var ui
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Backup") {
                Button("Back Up Data…") { ui.backUp() }
                Button("Restore from Backup…") { ui.restore() }
                Text("Automatic backups are kept (newest 20) in the data folder, and one is made before every import and restore.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Location") {
                if let dir = model.storeDirectory {
                    Text(dir.path).font(.callout).textSelection(.enabled)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([dir]) }
                }
            }
        }.formStyle(.grouped)
    }
}

private struct DesktopPane: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DesktopPanelController.enabledKey) private var enabled = false
    @AppStorage(DesktopPanelController.listKey) private var listID = ""
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Desktop panel") {
                Toggle("Show outstanding tasks on the desktop", isOn: $enabled)
                Picker("Show", selection: $listID) {
                    Text("All lists").tag("")
                    ForEach(model.db.lists) { Text($0.name).tag($0.id.uuidString) }
                }
                Text("The panel appears only while there are outstanding tasks, can be dragged and resized, and stays on every Space. Recurring tasks appear once they are due. While it is enabled, closing the window keeps the app running in the background.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Startup") {
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                Text("Needed if you want the panel and hourly reminder refresh available after a restart. Reminders already scheduled with macOS fire either way.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { model.lastError = "Could not change the login item: \(error.localizedDescription)" }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if on && !launchAtLogin { model.lastError = "macOS needs approval: enable Personal Reminders in System Settings → General → Login Items." }
    }
}

private struct GeneralPane: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    var body: some View {
        @Bindable var ui = ui
        Form {
            Section("Primary list") {
                Picker("Primary list", selection: Binding(get: { ui.primaryList?.id }, set: { ui.primaryListID = $0 })) {
                    ForEach(model.db.lists) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                HStack { BadgeView(count: ui.primaryCount, size: 28); Text("Outstanding tasks in the primary list: red when there are any, green at zero.").font(.callout).foregroundStyle(.secondary) }
                Toggle("Show in menu bar", isOn: $ui.showMenuBar)
            }
        }.formStyle(.grouped)
    }
}
