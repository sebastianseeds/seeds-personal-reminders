import AppKit
import UniformTypeIdentifiers

/// Thin wrappers over the native open/save panels.
enum Panels {
    static var markdownTypes: [UTType] { [UTType(filenameExtension: "md"), UTType("net.daringfireball.markdown"), .plainText].compactMap { $0 } }

    static func openMarkdown() -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = markdownTypes
        p.allowsMultipleSelection = false
        p.message = "Choose a Markdown checklist to import"
        return p.runModal() == .OK ? p.url : nil
    }

    static func saveMarkdown(suggestedName: String) -> URL? {
        let p = NSSavePanel()
        p.allowedContentTypes = markdownTypes.prefix(1).map { $0 }
        p.nameFieldStringValue = suggestedName + ".md"
        p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }

    static func openBackup() -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.allowsMultipleSelection = false
        p.message = "Choose a Reminders backup (.json) to restore"
        return p.runModal() == .OK ? p.url : nil
    }

    static func saveBackup() -> URL? {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        p.nameFieldStringValue = "Reminders Backup \(f.string(from: Date())).json"
        return p.runModal() == .OK ? p.url : nil
    }

    static func confirm(_ message: String, detail: String, action: String) -> Bool {
        let a = NSAlert()
        a.messageText = message; a.informativeText = detail
        a.addButton(withTitle: action); a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }
}
