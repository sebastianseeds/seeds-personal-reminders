import AppKit
import Observation
import RemindersCore

enum SidebarItem: Hashable {
    case today, upcoming, all, completed
    case list(UUID)
}

struct NotifyRequest: Identifiable {
    let id = UUID()
    var taskIDs: Set<UUID>
}

struct ImportDraft: Identifiable {
    let id = UUID()
    var text: String
    var defaultName: String
}

/// View-level state shared by views and menu commands.
@MainActor @Observable
final class UIState {
    let model: AppModel
    let notifications: NotificationService

    var selection: SidebarItem? = .all
    var taskSelection = Set<UUID>()
    var showInspector = false
    var focusTaskID: UUID?
    var renamingListID: UUID?
    var renamingCategoryID: UUID?
    var importDraft: ImportDraft?
    var notifyRequest: NotifyRequest?

    var hideCompleted: Bool { didSet { UserDefaults.standard.set(hideCompleted, forKey: "hideCompleted") } }
    var collapsed: Set<UUID> {
        didSet { UserDefaults.standard.set(collapsed.map(\.uuidString), forKey: "collapsedCategories") }
    }

    init(model: AppModel, notifications: NotificationService) {
        self.model = model; self.notifications = notifications
        primaryListID = UserDefaults.standard.string(forKey: PrimaryList.defaultsKey).flatMap(UUID.init)
        showMenuBar = UserDefaults.standard.object(forKey: "showMenuBar") as? Bool ?? true
        hideCompleted = UserDefaults.standard.bool(forKey: "hideCompleted")
        collapsed = Set((UserDefaults.standard.stringArray(forKey: "collapsedCategories") ?? []).compactMap(UUID.init))
    }

    var primaryListID: UUID? {
        didSet { UserDefaults.standard.set(primaryListID?.uuidString, forKey: PrimaryList.defaultsKey); model.onChange?(model.db) }
    }
    var primaryList: TaskList? { PrimaryList.resolve(primaryListID, in: model.db) }
    var primaryCount: Int { PrimaryList.count(in: model.db, primaryID: primaryListID, now: model.clock(), calendar: model.calendar) }
    var showMenuBar: Bool { didSet { UserDefaults.standard.set(showMenuBar, forKey: "showMenuBar") } }

    func updateDock() {
        NSApp?.applicationIconImage = BadgeImage.make(count: primaryCount, size: 512, corner: 0.225, inset: 0.06)
    }

    var currentListID: UUID? { if case .list(let id) = selection { return id } else { return nil } }

    var selectedLists: [TaskList] {
        if let id = currentListID, let l = model.db.list(id) { return [l] }
        return model.db.lists
    }

    // MARK: Creating things

    func addTask(listID: UUID? = nil, categoryID: UUID?? = nil) {
        var listID = listID ?? currentListID ?? model.db.lists.first?.id
        if listID == nil {
            listID = model.addList(name: "Tasks"); selection = .list(listID!)
        }
        let lid = listID!
        let cats = model.db.categories(in: lid)
        var cat: UUID?
        if let explicit = categoryID { cat = explicit }
        else if let t = taskSelection.compactMap({ model.task($0) }).first(where: { $0.listID == lid }) { cat = t.categoryID }
        else { cat = cats.first?.id }
        if let c = cat { collapsed.remove(c) }
        let id = model.addTask(listID: lid, categoryID: cat)
        taskSelection = [id]
        focusTaskID = id
    }

    func addCategory() {
        guard let lid = currentListID ?? model.db.lists.first?.id else { addList(); return }
        if currentListID == nil { selection = .list(lid) }
        renamingCategoryID = model.addCategory(listID: lid)
    }

    func addList() {
        let id = model.addList()
        selection = .list(id)
        renamingListID = id
    }

    func deleteSelectedTasks() {
        model.deleteTasks(taskSelection)
        taskSelection = []
    }

    func completeSelectedTasks() { for id in taskSelection { model.toggleComplete(id) } }

    // MARK: Markdown

    /// Primary import action: pick a .md file, then review it in the import window.
    func importMarkdown() {
        if let url = Panels.openMarkdown() { openFile(url) }
    }

    /// Used by the file picker, drag and drop, and "Open With".
    func openFile(_ url: URL) {
        do {
            let text = try MarkdownFile.read(url)
            importDraft = ImportDraft(text: text, defaultName: url.deletingPathExtension().lastPathComponent)
        } catch { model.lastError = error.localizedDescription }
    }

    /// Opens the import window with the clipboard prefilled when it looks like Markdown.
    func importPasted() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        importDraft = ImportDraft(text: MarkdownFile.looksLikeMarkdown(text) ? text : "", defaultName: "Imported")
    }

    func loadExample() {
        do { importDraft = ImportDraft(text: try MarkdownFile.example(), defaultName: "Personal Admin") }
        catch { model.lastError = error.localizedDescription }
    }

    func exportMarkdown() {
        let lists = selectedLists
        guard !lists.isEmpty else { return }
        let name = lists.count == 1 ? lists[0].name : "Reminders"
        guard let url = Panels.saveMarkdown(suggestedName: name) else { return }
        do { try model.exportMarkdown(lists: lists).write(to: url, atomically: true, encoding: .utf8) }
        catch { model.lastError = "Export failed: \(error.localizedDescription)" }
    }

    func copyMarkdown() {
        let md = model.exportMarkdown(lists: selectedLists)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(md, forType: .string)
    }

    // MARK: Backup

    func backUp() { if let url = Panels.saveBackup() { model.backUp(to: url) } }
    func restore() {
        guard let url = Panels.openBackup() else { return }
        if Panels.confirm("Restore this backup?", detail: "Your current data will be replaced. A safety backup is saved first, and you can undo with ⌘Z.", action: "Restore") {
            model.restore(from: url); taskSelection = []; selection = .all
        }
    }

    // MARK: Drag & drop

    static let taskPrefix = "reminders-tasks:"
    static let categoryPrefix = "reminders-category:"

    func dragPayload(for task: TaskItem) -> String {
        let ids = taskSelection.contains(task.id) ? taskSelection : [task.id]
        return Self.taskPrefix + ids.map(\.uuidString).joined(separator: ",")
    }

    /// Drop onto a task row (insert before it) or a category header (append). Returns whether it was handled.
    func handleDrop(_ items: [String], listID: UUID, categoryID: UUID?, before: UUID?, onHeader: Bool = false) -> Bool {
        var handled = false
        for item in items {
            if item.hasPrefix(Self.taskPrefix) {
                let ids = Set(item.dropFirst(Self.taskPrefix.count).split(separator: ",").compactMap { UUID(uuidString: String($0)) })
                if ids.isEmpty { continue }
                model.moveTasks(ids, toList: listID, category: categoryID, before: before); handled = true
            } else if item.hasPrefix(Self.categoryPrefix), onHeader, let moving = UUID(uuidString: String(item.dropFirst(Self.categoryPrefix.count))) {
                model.moveCategory(moving, before: categoryID); handled = true
            }
        }
        return handled
    }
}
