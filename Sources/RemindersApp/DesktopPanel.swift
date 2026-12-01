import AppKit
import RemindersCore
import SwiftUI

/// Borderless panel pinned just above the desktop icons, on every Space. It is shown only while the
/// user has enabled it and the chosen list has outstanding tasks.
@MainActor
final class DesktopPanelController {
    static let enabledKey = "panelEnabled"
    static let listKey = "panelListID"

    private let model: AppModel
    private var panel: NSPanel?

    init(model: AppModel) {
        self.model = model
        // Settings toggles are stored in UserDefaults; react to any change (cheap and idempotent).
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var listID: UUID? { UserDefaults.standard.string(forKey: Self.listKey).flatMap(UUID.init) }

    func refresh() {
        let enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        let tasks = DesktopPanelLogic.tasks(in: model.db, listID: listID, now: model.clock(), calendar: model.calendar)
        if DesktopPanelLogic.shouldShow(enabled: enabled, tasks: tasks) { show() } else { panel?.orderOut(nil) }
    }

    private func show() {
        if panel == nil { panel = makePanel() }
        if let p = panel, !p.isVisible { p.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 300),
                        styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.isMovableByWindowBackground = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        p.minSize = NSSize(width: 180, height: 100)
        p.contentView = NSHostingView(rootView: DesktopPanelView().environment(model))
        if !p.setFrameUsingName("DesktopPanel"), let screen = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: screen.maxX - 280, y: screen.maxY - 320))
        }
        p.setFrameAutosaveName("DesktopPanel")
        return p
    }
}

struct DesktopPanelView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DesktopPanelController.listKey) private var listIDString = ""

    var body: some View {
        let listID = UUID(uuidString: listIDString)
        let tasks = DesktopPanelLogic.tasks(in: model.db, listID: listID, now: model.clock(), calendar: model.calendar)
        let title = listID.flatMap { model.db.list($0)?.name } ?? "Tasks"
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Text("\(tasks.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { AppEnvironment.shared.showMainWindow() } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(.borderless).help("Open Personal Reminders")
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            Divider()
            if tasks.isEmpty {
                Text("All done").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(tasks) { t in row(t, showList: listID == nil) }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))
        .padding(1)
    }

    private func row(_ t: TaskItem, showList: Bool) -> some View {
        let overdue = t.due.map { $0 < (t.dueHasTime ? model.clock() : model.calendar.startOfDay(for: model.clock())) } ?? false
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { model.toggleComplete(t.id) } label: { Image(systemName: "circle") }
                .buttonStyle(.plain).help("Complete")
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.callout).lineLimit(2)
                let sub = [showList ? model.db.list(t.listID)?.name : nil,
                           t.due.map { $0.formatted(t.dueHasTime ? .dateTime.month(.abbreviated).day().hour().minute() : .dateTime.month(.abbreviated).day()) }]
                    .compactMap { $0 }.joined(separator: " · ")
                if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(overdue ? Color.red : Color.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}
