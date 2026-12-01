import RemindersCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    @AppStorage("panelEnabled") private var widgetOn = false

    var body: some View {
        @Bindable var ui = ui
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 320)
        } detail: {
            DetailView(item: ui.selection ?? .all)
        }
        .inspector(isPresented: $ui.showInspector) {
            InspectorView()
                .inspectorColumnWidth(min: 280, ideal: 320, max: 440)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { if let l = ui.primaryList { ui.selection = .list(l.id) } } label: { BadgeView(count: ui.primaryCount, size: 24) }
                    .buttonStyle(.plain).help("\(ui.primaryCount) outstanding in \(ui.primaryList?.name ?? "primary list")")
            }
            ToolbarItemGroup {
                Button { ui.addTask() } label: { Label("Add Task", systemImage: "plus") }
                    .help("Add Task (⌘N)")
                Button { ui.addCategory() } label: { Label("Add Category", systemImage: "rectangle.stack.badge.plus") }
                    .help("Add Category (⇧⌘N)")
                Button { ui.addList() } label: { Label("Add List", systemImage: "folder.badge.plus") }
                    .help("Add List (⌥⌘N)")
            }
            ToolbarItemGroup {
                Button { ui.importMarkdown() } label: { Label("Import Markdown", systemImage: "square.and.arrow.down") }
                    .help("Import a Markdown file (⌘I)")
                Menu {
                    Button("Export List as Markdown…") { ui.exportMarkdown() }
                    Button("Copy List as Markdown") { ui.copyMarkdown() }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export as Markdown (⌘E)")
                Toggle(isOn: $ui.hideCompleted) {
                    Label("Hide Completed", systemImage: ui.hideCompleted ? "eye.slash" : "eye")
                }
                .help(ui.hideCompleted ? "Show completed tasks (⇧⌘H)" : "Hide completed tasks (⇧⌘H)")
                Toggle(isOn: $widgetOn) { Label("Desktop Widget", systemImage: widgetOn ? "rectangle.inset.filled.on.rectangle" : "rectangle.on.rectangle") }
                    .help(widgetOn ? "Hide desktop widget (⌥⌘W)" : "Show desktop widget (⌥⌘W)")
                Toggle(isOn: $ui.showInspector) { Label("Details", systemImage: "sidebar.trailing") }
                    .help("Show task details (⌥⌘I)")
            }
        }
        .sheet(item: $ui.importDraft) { draft in ImportSheet(draft: draft) }
        .onOpenURL { url in
            guard ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) else { return }
            AppEnvironment.shared.showMainWindow(); ui.openFile(url)
        }
        .sheet(item: $ui.notifyRequest) { NotifySheet(request: $0) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { ["md", "markdown", "txt"].contains($0.pathExtension.lowercased()) }) else { return false }
            ui.openFile(url); return true
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("OK") { model.lastError = nil }
        } message: { Text(model.lastError ?? "") }
        .alert("Data recovered", isPresented: Binding(get: { model.startupNotice != nil }, set: { if !$0 { model.startupNotice = nil } })) {
            Button("OK") { model.startupNotice = nil }
        } message: { Text(model.startupNotice ?? "") }
        .onAppear {
            if let um = undoManager { model.undoManager = um }
            AppEnvironment.shared.openMainWindow = { openWindow(id: "main") }
        }
        .onChange(of: undoManager) { _, um in if let um { model.undoManager = um } }
        .onChange(of: model.db.tasks.count) { _, _ in
            let ids = Set(model.db.tasks.map(\.id))
            if !ui.taskSelection.isSubset(of: ids) { ui.taskSelection.formIntersection(ids) }
        }
        .onChange(of: model.db.lists) { _, lists in
            if let id = ui.currentListID, !lists.contains(where: { $0.id == id }) { ui.selection = .all }
        }
    }
}

struct DetailView: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem

    var title: String {
        switch item {
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .all: "All"
        case .completed: "Completed"
        case .list(let id): model.db.list(id)?.name ?? "List"
        }
    }

    var body: some View {
        TaskListView(item: item)
            .navigationTitle(title)
    }
}
