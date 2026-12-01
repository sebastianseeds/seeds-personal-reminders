import RemindersCore
import SwiftUI

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui

    var body: some View {
        let list = ui.primaryList
        let tasks = list.map { DesktopPanelLogic.tasks(in: model.db, listID: $0.id, now: model.clock(), calendar: model.calendar) } ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack { BadgeView(count: tasks.count, size: 22); Text(list?.name ?? "No lists").font(.headline) }
            Divider()
            if tasks.isEmpty { Text("All done").foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tasks.prefix(50)) { t in
                        HStack { Button { model.toggleComplete(t.id) } label: { Image(systemName: "circle") }.buttonStyle(.plain)
                            Text(t.title).lineLimit(2) }
                    }
                }
            }.frame(maxHeight: 300)
            Divider()
            Button("Open Personal Reminders") { AppEnvironment.shared.showMainWindow() }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .padding(12).frame(width: 300)
    }
}
