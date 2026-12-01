import Foundation

/// Safe reading of Markdown files, plus the bundled example document.
public enum MarkdownFile {
    public static let maxBytes = 5_000_000
    public static let exampleName = "PersonalAdmin"

    public struct ReadError: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    public static func read(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        let size: Int
        do { size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
        catch { throw ReadError(message: "Could not read \(name): \(error.localizedDescription)") }
        guard size <= maxBytes else { throw ReadError(message: "\(name) is too large to be a task list (over 5 MB).") }
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch { throw ReadError(message: "Could not read \(name): \(error.localizedDescription)") }
        guard !data.contains(0), var text = String(data: data, encoding: .utf8) else {
            throw ReadError(message: "\(name) is not UTF-8 text, so it can't be imported.")
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    /// Heuristic used to decide whether clipboard text should prefill the import window.
    public static func looksLikeMarkdown(_ text: String) -> Bool {
        text.split(separator: "\n").contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("# ") || t.hasPrefix("## ") || t.hasPrefix("- [ ]") || t.lowercased().hasPrefix("- [x]")
        }
    }

    public static func exampleURL(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: exampleName, withExtension: "md")
    }

    public static func example(in bundle: Bundle = .main) throws -> String {
        guard let url = exampleURL(in: bundle) else { throw ReadError(message: "The example file is missing from the app bundle.") }
        return try read(url)
    }
}
