import AppKit
import RemindersCore
import SwiftUI

@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()
    let model: AppModel
    let notifications: NotificationService
    let ui: UIState
    let panel: DesktopPanelController
    var openMainWindow: (() -> Void)?

    private init() {
        model = AppModel.bootstrap(store: DatabaseStore())
        notifications = NotificationService()
        ui = UIState(model: model, notifications: notifications)
        panel = DesktopPanelController(model: model)
        let n = notifications, m = model, p = panel
        let u = ui
        model.onChange = { db in n.scheduleReconcile(db, calendar: m.calendar); p.refresh(); u.updateDock() }
        Task { await n.refreshStatus(); n.scheduleReconcile(m.db, calendar: m.calendar); p.refresh(); u.updateDock() }
        // Hourly refresh: moves overdue tasks to OS-level repeating reminders and updates the desktop panel
        // without the user having to open the app.
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in n.scheduleReconcile(m.db, calendar: .current); p.refresh() }
        }
        // Re-plan whenever the app is activated (time zone / DST / date changes, overdue transitions).
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in n.scheduleReconcile(m.db, calendar: .current); p.refresh(); u.updateDock() }
        }
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { !($0 is NSPanel) && ($0.identifier?.rawValue.contains("main") ?? false) }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else { openMainWindow?() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            let env = AppEnvironment.shared
            env.model.saveNow()
            // Best effort: leave the current count on the installed app's icon for when it isn't running.
            let path = Bundle.main.bundlePath
            if path.hasPrefix("/Applications/") {
                NSWorkspace.shared.setIcon(BadgeImage.make(count: env.ui.primaryCount, size: 512, corner: 0.225, inset: 0.06),
                                           forFile: path, options: [])
            }
        }
    }
    /// Keep running after the window closes so the Dock badge, menu bar item and reminders stay live. Quit with ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { AppEnvironment.shared.showMainWindow() }
        return false
    }
}

@main
struct RemindersApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let env = AppEnvironment.shared

    var body: some Scene {
        Window("Personal Reminders", id: "main") {
            ContentView()
                .environment(env.model)
                .environment(env.ui)
                .environment(env.notifications)
                .frame(minWidth: 760, minHeight: 440)
        }
        .defaultSize(width: 1040, height: 700)
        .commands { AppCommands(ui: env.ui) }

        MenuBarExtra(isInserted: Binding(get: { env.ui.showMenuBar }, set: { env.ui.showMenuBar = $0 })) {
            MenuBarContent().environment(env.model).environment(env.ui)
        } label: {
            Image(nsImage: BadgeImage.make(count: env.ui.primaryCount, size: 18, corner: 0.25))
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(env.model)
                .environment(env.ui)
                .environment(env.notifications)
        }
    }
}

struct AppCommands: Commands {
    let ui: UIState
    var widgetOn: Bool { UserDefaults.standard.bool(forKey: "panelEnabled") }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Task") { ui.addTask() }.keyboardShortcut("n")
            Button("New Category") { ui.addCategory() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New List") { ui.addList() }.keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Import Markdown…") { ui.importMarkdown() }.keyboardShortcut("i")
            Button("Paste Markdown to Import…") { ui.importPasted() }.keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Export List as Markdown…") { ui.exportMarkdown() }.keyboardShortcut("e")
            Button("Copy List as Markdown") { ui.copyMarkdown() }.keyboardShortcut("e", modifiers: [.command, .shift])
            Divider()
            Button("Back Up Data…") { ui.backUp() }
            Button("Restore from Backup…") { ui.restore() }
        }
        CommandGroup(replacing: .help) {
            Button("Load Example List…") { ui.loadExample() }
        }
        CommandMenu("Task") {
            Button("Complete / Uncomplete") { ui.completeSelectedTasks() }
                .keyboardShortcut(.return, modifiers: .command).disabled(ui.taskSelection.isEmpty)
            Button("Delete") { ui.deleteSelectedTasks() }
                .keyboardShortcut(.delete, modifiers: .command).disabled(ui.taskSelection.isEmpty)
            Divider()
            Button(ui.hideCompleted ? "Show Completed Tasks" : "Hide Completed Tasks") { ui.hideCompleted.toggle() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button(widgetOn ? "Hide Desktop Widget" : "Show Desktop Widget") { UserDefaults.standard.set(!widgetOn, forKey: "panelEnabled") }
                .keyboardShortcut("w", modifiers: [.command, .option])
            Button(ui.showInspector ? "Hide Details" : "Show Details") { ui.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
