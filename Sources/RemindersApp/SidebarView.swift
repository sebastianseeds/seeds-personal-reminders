import RemindersCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui

    var body: some View {
        @Bindable var ui = ui
        let counts = Queries(db: model.db, calendar: model.calendar, now: model.clock())
        List(selection: $ui.selection) {
            Section {
                Label("Today", systemImage: "calendar").badge(counts.today.count).tag(SidebarItem.today)
                Label("Upcoming", systemImage: "calendar.badge.clock").badge(counts.upcoming.count).tag(SidebarItem.upcoming)
                Label("All", systemImage: "tray.full").badge(counts.all.count).tag(SidebarItem.all)
                Label("Completed", systemImage: "checkmark.circle").tag(SidebarItem.completed)
            }
            Section("Lists") {
                ForEach(model.db.lists) { list in
                    SidebarListRow(list: list).tag(SidebarItem.list(list.id))
                }
                .onMove { model.moveLists(from: $0, to: $1) }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if let id = ui.currentListID { model.deleteList(id); ui.selection = .all }
        }
        .overlay {
            if model.db.lists.isEmpty {
                // Nothing to show in the Lists section yet; the hint sits below the smart views.
                VStack { Spacer(); Text("⌥⌘N to add a list, or import a Markdown file with ⌘I")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding() }
            }
        }
    }
}

struct SidebarListRow: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let list: TaskList
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if ui.renamingListID == list.id {
                TextField("List name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(commit)
                    .onExitCommand { ui.renamingListID = nil }
                    .onAppear { draft = list.name; focused = true }
                    .onChange(of: focused) { _, f in if !f { commit() } }
            } else {
                Label(list.name, systemImage: ui.primaryList?.id == list.id ? "star.fill" : "list.bullet")
                    .badge(model.db.tasks.filter { $0.listID == list.id && !$0.isCompleted }.count)
                    .onTapGesture(count: 2) { ui.renamingListID = list.id }
            }
        }
        .contextMenu {
            Button("Set as Primary List") { ui.primaryListID = list.id }
            Button("Rename") { ui.renamingListID = list.id }
            Button("Add Category") { ui.selection = .list(list.id); ui.addCategory() }
            Divider()
            Button("Export as Markdown…") { ui.selection = .list(list.id); ui.exportMarkdown() }
            Divider()
            Button("Delete List", role: .destructive) {
                model.deleteList(list.id)
            }
        }
    }

    private func commit() {
        guard ui.renamingListID == list.id else { return }
        model.renameList(list.id, to: draft)
        ui.renamingListID = nil
    }
}

/// Derived task sets for the aggregate views.
struct Queries {
    let db: Database
    let calendar: Calendar
    let now: Date

    private var startOfTomorrow: Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
    }
    var all: [TaskItem] { db.tasks.filter { !$0.isCompleted } }
    var today: [TaskItem] {
        all.filter { ($0.due ?? .distantFuture) < startOfTomorrow }.sorted { ($0.due ?? .distantPast) < ($1.due ?? .distantPast) }
    }
    var upcoming: [TaskItem] {
        all.filter { ($0.due ?? .distantPast) >= startOfTomorrow }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }
    var completed: [TaskItem] { db.tasks.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) } }
}
