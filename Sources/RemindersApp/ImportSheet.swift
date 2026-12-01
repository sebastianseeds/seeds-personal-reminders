import RemindersCore
import SwiftUI

struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss
    let draft: ImportDraft

    private enum Choice: Hashable { case byHeading, list(UUID) }
    @State private var text: String
    @State private var choice: Choice = .byHeading
    @State private var skipDuplicates = true
    @State private var defaultName: String
    @State private var remind = false
    @State private var remindTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()

    init(draft: ImportDraft) {
        self.draft = draft
        _text = State(initialValue: draft.text)
        _defaultName = State(initialValue: draft.defaultName)
    }

    private var target: ImportTarget {
        switch choice {
        case .byHeading: .byHeading(defaultListName: defaultName)
        case .list(let id): .existingList(id)
        }
    }

    var body: some View {
        let plan = model.makeImportPlan(markdown: text, target: target)
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Picker("Import into", selection: $choice) {
                    Text("Lists from headings (new or matching)").tag(Choice.byHeading)
                    if !model.db.lists.isEmpty { Divider() }
                    ForEach(model.db.lists) { Text("Existing list: \($0.name)").tag(Choice.list($0.id)) }
                }.frame(maxWidth: 440)
                Toggle("Skip duplicates", isOn: $skipDuplicates)
                Spacer()
            }
            .padding(12)
            HStack(spacing: 12) {
                Button("Open File…") { if let u = Panels.openMarkdown() { load(u) } }
                Button("Paste from Clipboard") {
                    if let t = NSPasteboard.general.string(forType: .string), !t.isEmpty { text = t; defaultName = "Imported" }
                }
                Button("Load Example") {
                    if let t = try? MarkdownFile.example() { text = t; defaultName = "Personal Admin" }
                }
                Spacer()
                Toggle("Remind daily until done, at", isOn: $remind)
                DatePicker("", selection: $remindTime, displayedComponents: .hourAndMinute).labelsHidden().disabled(!remind)
            }
            .padding(.horizontal, 12).padding(.bottom, 10)
            Divider()
            HSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Markdown").font(.caption).foregroundStyle(.secondary).padding(8)
                    TextEditor(text: $text).font(.system(.body, design: .monospaced))
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("Paste Markdown here, or use Open File… above.\n\n# List name\n## Category\n- [ ] Task\n  - repeat: weekly")
                                    .font(.system(.body, design: .monospaced)).foregroundStyle(.tertiary)
                                    .padding(.top, 8).padding(.leading, 6).allowsHitTesting(false)
                            }
                        }
                }.frame(minWidth: 280)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Preview").font(.caption).foregroundStyle(.secondary).padding(8)
                    PreviewList(plan: plan, skipDuplicates: skipDuplicates)
                }.frame(minWidth: 340)
            }
            Divider()
            HStack {
                Text(summary(plan)).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") {
                    let c = Calendar.current.dateComponents([.hour, .minute], from: remindTime)
                    let reminder = remind ? NotificationSchedule(nudge: .daily, hour: c.hour ?? 9, minute: c.minute ?? 0) : nil
                    let result = model.applyImport(plan, skipDuplicates: skipDuplicates, defaultReminder: reminder)
                    if reminder != nil {
                        Task { await ui.notifications.ensureAuthorization(); ui.notifications.scheduleReconcile(model.db, calendar: model.calendar) }
                    }
                    if let first = result.affectedListIDs.first { ui.selection = .list(first) }
                    ui.taskSelection = []
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan.isEmpty || (plan.taskCount == 0 && plan.lists.allSatisfy { $0.categories.allSatisfy { $0.name == nil } }))
            }.padding(12)
        }
        .frame(minWidth: 880, minHeight: 560)
        .onAppear {
            let doc = model.parseMarkdown(draft.text)
            if text.isEmpty { return }
            if let id = ui.currentListID, doc.lists.allSatisfy({ $0.name == nil }), !doc.lists.isEmpty { choice = .list(id) }
        }
    }

    private func load(_ url: URL) {
        do { text = try MarkdownFile.read(url); defaultName = url.deletingPathExtension().lastPathComponent }
        catch { model.lastError = error.localizedDescription }
    }

    private func summary(_ plan: ImportPlan) -> String {
        let dups = plan.duplicateCount
        var s = "\(plan.taskCount) task\(plan.taskCount == 1 ? "" : "s") in \(plan.lists.count) list\(plan.lists.count == 1 ? "" : "s")"
        if dups > 0 { s += skipDuplicates ? " · \(dups) duplicate\(dups == 1 ? "" : "s") will be skipped" : " · \(dups) duplicate\(dups == 1 ? "" : "s") will be imported anyway" }
        let w = plan.diagnostics.filter { $0.severity == .warning }.count
        if w > 0 { s += " · \(w) warning\(w == 1 ? "" : "s")" }
        return s
    }
}

private struct PreviewList: View {
    @Environment(AppModel.self) private var model
    let plan: ImportPlan
    let skipDuplicates: Bool

    var body: some View {
        List {
            ForEach(Array(plan.lists.enumerated()), id: \.offset) { _, list in
                Section {
                    ForEach(Array(list.categories.enumerated()), id: \.offset) { _, cat in
                        if let name = cat.name {
                            Label(name, systemImage: "folder").font(.subheadline.weight(.semibold))
                                .badge(cat.isExisting ? Text("existing") : Text("new"))
                        }
                        ForEach(Array(cat.tasks.enumerated()), id: \.offset) { _, t in
                            row(t).padding(.leading, cat.name == nil ? 0 : 14)
                        }
                    }
                } header: {
                    HStack {
                        Text(list.name).font(.headline)
                        Text(list.existingID == nil ? "new list" : "existing list").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !plan.diagnostics.isEmpty {
                Section("Issues") {
                    ForEach(plan.diagnostics) { d in
                        Label {
                            Text((d.line > 0 ? "Line \(d.line): " : "") + d.message).font(.callout)
                        } icon: {
                            Image(systemName: d.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle")
                                .foregroundStyle(d.severity == .warning ? .orange : .secondary)
                        }
                    }
                }
            }
        }
        .overlay { if plan.isEmpty && plan.diagnostics.isEmpty { Text("Paste or type Markdown on the left.").foregroundStyle(.secondary) } }
    }

    private func row(_ t: ImportPlan.PlannedTask) -> some View {
        let p = t.parsed
        let dates = MarkdownDates(calendar: model.calendar)
        var meta: [String] = []
        if let d = p.due { meta.append("due " + dates.format(d, hasTime: p.dueHasTime)) }
        if let r = p.recurrence { meta.append(r.summary.lowercased()) }
        if p.priority != .none { meta.append(p.priority.label.lowercased() + " priority") }
        if let n = p.notification { meta.append("notify " + n.markdown) }
        if !p.notes.isEmpty { meta.append("notes") }
        let skipped = t.isDuplicate && skipDuplicates
        return HStack(alignment: .top) {
            Image(systemName: p.isCompleted ? "checkmark.circle.fill" : "circle").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.title).strikethrough(skipped)
                if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if t.isDuplicate {
                Text(skipped ? "duplicate – skipped" : "duplicate").font(.caption).foregroundStyle(.orange)
            }
        }
        .opacity(skipped ? 0.5 : 1)
    }
}
