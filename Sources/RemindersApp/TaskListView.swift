import RemindersCore
import SwiftUI

private struct TaskSection: Identifiable {
    var id: String
    var title: String?
    var categoryID: UUID?
    var listID: UUID?
    var isCategory = false
    var tasks: [TaskItem]
}

struct TaskListView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let item: SidebarItem

    private var isListScope: Bool { if case .list = item { return true } else { return false } }

    private func sections() -> [TaskSection] {
        let db = model.db
        let q = Queries(db: db, calendar: model.calendar, now: model.clock())
        func visible(_ t: [TaskItem]) -> [TaskItem] { ui.hideCompleted ? t.filter { !$0.isCompleted } : t }
        switch item {
        case .today: return [TaskSection(id: "today", title: nil, tasks: q.today)]
        case .upcoming: return [TaskSection(id: "upcoming", title: nil, tasks: q.upcoming)]
        case .completed: return [TaskSection(id: "completed", title: nil, tasks: q.completed)]
        case .all:
            return db.lists.map { l in TaskSection(id: "list.\(l.id)", title: l.name, tasks: q.all.filter { $0.listID == l.id }) }
                .filter { !$0.tasks.isEmpty }
        case .list(let id):
            let cats = db.categories(in: id)
            var out: [TaskSection] = []
            let loose = visible(db.tasks(in: id, category: nil))
            if !loose.isEmpty || cats.isEmpty {
                out.append(TaskSection(id: "loose.\(id)", title: cats.isEmpty ? nil : "Uncategorized", listID: id, tasks: loose))
            }
            for c in cats {
                out.append(TaskSection(id: "cat.\(c.id)", title: c.name, categoryID: c.id, listID: id, isCategory: true,
                                       tasks: visible(db.tasks(in: id, category: c.id))))
            }
            return out
        }
    }

    var body: some View {
        @Bindable var ui = ui
        let secs = sections()
        let empty = secs.allSatisfy { $0.tasks.isEmpty && !$0.isCategory }
        Group {
            if empty && !(isListScope) && item != .completed {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: "checkmark.circle")
                } description: {
                    Text("Nothing here. Add a task with ⌘N or import a Markdown file with ⌘I.")
                } actions: {
                    Button("Import Markdown…") { ui.importMarkdown() }.buttonStyle(.borderedProminent)
                    Button("Load Example") { ui.loadExample() }
                }
            } else if case .list(let id) = item, model.db.categories(in: id).isEmpty, model.db.tasks(in: id, category: nil).isEmpty {
                ContentUnavailableView {
                    Label("Empty List", systemImage: "list.bullet")
                } description: {
                    Text("Add a task with ⌘N, a category with ⇧⌘N, or import a Markdown file with ⌘I.")
                } actions: {
                    Button("Import Markdown…") { ui.importMarkdown() }.buttonStyle(.borderedProminent)
                    Button("Load Example") { ui.loadExample() }
                }
            } else {
                List(selection: $ui.taskSelection) {
                    ForEach(secs) { sec in
                        Section {
                            if !(sec.isCategory && sec.categoryID.map(ui.collapsed.contains) == true) {
                                ForEach(sec.tasks) { t in
                                    TaskRow(task: t, showList: item != .all && !isListScope)
                                }
                            }
                        } header: {
                            if sec.title != nil { SectionHeader(title: sec.title!, categoryID: sec.categoryID, listID: sec.listID,
                                                                  isCategory: sec.isCategory, count: sec.tasks.count) }
                        }
                    }
                    if item == .completed { RecurringHistory() }
                }
                .listStyle(.inset)
                .onDeleteCommand { ui.deleteSelectedTasks() }
            }
        }
    }

    private var emptyTitle: String {
        switch item { case .today: "Nothing Due Today"; case .upcoming: "Nothing Upcoming"; default: "No Tasks" }
    }
}

private struct SectionHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let title: String
    let categoryID: UUID?
    let listID: UUID?
    let isCategory: Bool
    let count: Int
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var isCollapsed: Bool { categoryID.map(ui.collapsed.contains) ?? false }
    private var isRenaming: Bool { categoryID != nil && ui.renamingCategoryID == categoryID }

    var body: some View {
        HStack(spacing: 6) {
            if isCategory, let cid = categoryID {
                Button { withAnimation(.snappy(duration: 0.18)) { toggle(cid) } } label: {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .font(.caption.weight(.semibold)).frame(width: 14)
                }.buttonStyle(.plain).help(isCollapsed ? "Expand" : "Collapse")
            }
            if isRenaming {
                TextField("Category name", text: $draft)
                    .textFieldStyle(.roundedBorder).focused($focused).onSubmit(commit)
                    .onExitCommand { ui.renamingCategoryID = nil }
                    .onAppear { draft = title; focused = true }
                    .onChange(of: focused) { _, f in if !f { commit() } }
            } else {
                Text(title).font(.headline)
                    .onTapGesture(count: 2) { if isCategory { ui.renamingCategoryID = categoryID } }
            }
            Text("\(count)").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if isCategory || listID != nil, let lid = listID {
                Button { ui.addTask(listID: lid, categoryID: .some(categoryID)) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("Add task to \(title)")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if isCategory, let cid = categoryID, !isRenaming { withAnimation(.snappy(duration: 0.18)) { toggle(cid) } } }
        .draggable(isCategory && categoryID != nil ? UIState.categoryPrefix + categoryID!.uuidString : "")
        .dropDestination(for: String.self) { items, _ in
            guard let lid = listID else { return false }
            return ui.handleDrop(items, listID: lid, categoryID: categoryID, before: nil, onHeader: true)
        }
        .contextMenu {
            if isCategory, let cid = categoryID, let lid = listID {
                Button("Add Task") { ui.addTask(listID: lid, categoryID: .some(cid)) }
                Button("Rename") { ui.renamingCategoryID = cid }
                let cats = model.db.categories(in: lid)
                if let i = cats.firstIndex(where: { $0.id == cid }) {
                    Button("Move Up") { model.moveCategory(cid, before: cats[i - 1].id) }.disabled(i == 0)
                    Button("Move Down") { model.moveCategory(cid, before: i + 2 < cats.count ? cats[i + 2].id : nil) }.disabled(i == cats.count - 1)
                }
                Divider()
                Button("Delete Category and Its Tasks", role: .destructive) { model.deleteCategory(cid) }
            }
        }
    }

    private func toggle(_ id: UUID) {
        if ui.collapsed.contains(id) { ui.collapsed.remove(id) } else { ui.collapsed.insert(id) }
    }

    private func commit() {
        guard let cid = categoryID, ui.renamingCategoryID == cid else { return }
        model.renameCategory(cid, to: draft)
        ui.renamingCategoryID = nil
    }
}

struct TaskRow: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let task: TaskItem
    var showList = false
    @State private var draft: String
    @FocusState private var focused: Bool

    init(task: TaskItem, showList: Bool) {
        self.task = task; self.showList = showList
        _draft = State(initialValue: task.title)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { model.toggleComplete(task.id) } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(task.isCompleted ? Color.accentColor : priorityColor)
            }
            .buttonStyle(.plain).help(task.isCompleted ? "Mark incomplete" : "Complete")

            VStack(alignment: .leading, spacing: 2) {
                TextField("Task", text: $draft)
                    .textFieldStyle(.plain)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .focused($focused)
                    .onSubmit(commit)
                if hasDetail { details }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .onChange(of: focused) { _, f in if !f { commit() } }
        .onChange(of: task.title) { _, t in if !focused { draft = t } }
        .onChange(of: ui.focusTaskID) { _, id in claimFocus(id) }
        .onAppear { claimFocus(ui.focusTaskID) }
        .draggable(ui.dragPayload(for: task))
        .dropDestination(for: String.self) { (items: [String], _: CGPoint) -> Bool in
            return ui.handleDrop(items, listID: task.listID, categoryID: task.categoryID, before: task.id)
        }
        .contextMenu { menu }
    }

    private func claimFocus(_ id: UUID?) {
        guard id == task.id else { return }
        focused = true; ui.focusTaskID = nil
    }

    private func commit() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { draft = task.title } else if t != task.title { model.setTitle(task.id, t) }
    }

    private var priorityColor: Color {
        switch task.priority { case .high: .red; case .medium: .orange; case .low: .blue; case .none: .secondary }
    }

    private var hasDetail: Bool {
        task.due != nil || task.recurrence != nil || !task.notes.isEmpty || task.priority != .none || showList
    }

    private var isOverdue: Bool {
        guard let due = task.due, !task.isCompleted else { return false }
        return task.dueHasTime ? due < model.clock() : due < model.calendar.startOfDay(for: model.clock())
    }

    @ViewBuilder private var details: some View {
        HStack(spacing: 8) {
            if showList, let l = model.db.list(task.listID) { Text(l.name) }
            if task.priority != .none {
                Text(String(repeating: "!", count: task.priority.rawValue)).foregroundStyle(priorityColor).fontWeight(.bold)
            }
            if let due = task.due {
                Text(due.formatted(task.dueHasTime ? .dateTime.month(.abbreviated).day().hour().minute() : .dateTime.month(.abbreviated).day()))
                    .foregroundStyle(isOverdue ? Color.red : Color.secondary)
            }
            if let r = task.recurrence { Label(r.summary, systemImage: "repeat").labelStyle(.titleAndIcon) }
            if task.notification != nil { Image(systemName: "bell") }
            if !task.notes.isEmpty {
                Text(task.notes.split(separator: "\n").first.map(String.init) ?? "").lineLimit(1)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var menu: some View {
        let ids: Set<UUID> = ui.taskSelection.contains(task.id) ? ui.taskSelection : [task.id]
        Button(task.isCompleted ? "Mark Incomplete" : "Complete") { for id in ids { model.toggleComplete(id) } }
        Button("Show Details") { ui.taskSelection = ids; ui.showInspector = true }
        Button("Set Reminder…") { ui.notifyRequest = NotifyRequest(taskIDs: ids) }
        Menu("Priority") {
            ForEach(Priority.allCases, id: \.self) { p in Button(p.label) { model.setPriority(ids, p) } }
        }
        Menu("Move to") {
            let cats = model.db.categories(in: task.listID)
            Button("Uncategorized") { model.moveTasks(ids, toList: task.listID, category: nil) }
            ForEach(cats) { c in Button(c.name) { model.moveTasks(ids, toList: task.listID, category: c.id) } }
            if model.db.lists.count > 1 {
                Divider()
                ForEach(model.db.lists.filter { $0.id != task.listID }) { l in
                    Button("List: \(l.name)") { model.moveTasks(ids, toList: l.id, category: nil) }
                }
            }
        }
        Divider()
        Button(ids.count > 1 ? "Delete \(ids.count) Tasks" : "Delete", role: .destructive) {
            model.deleteTasks(ids); ui.taskSelection.subtract(ids)
        }
    }
}

/// Read-only completion history of recurring tasks, shown in the Completed view.
private struct RecurringHistory: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let recurring = Set(model.db.tasks.filter { $0.recurrence != nil }.map(\.id))
        let records = model.db.completions.filter { recurring.contains($0.taskID) }.sorted { $0.completedAt > $1.completedAt }.prefix(100)
        if !records.isEmpty {
            Section("Recurring task history") {
                ForEach(records) { r in
                    HStack {
                        Image(systemName: "checkmark").foregroundStyle(.secondary)
                        Text(r.taskTitle)
                        Spacer()
                        Text(r.completedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
