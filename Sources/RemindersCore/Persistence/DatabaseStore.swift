import Foundation

public enum StoreError: Error, LocalizedError {
    case corrupt(String)
    case unsupportedVersion(Int)
    public var errorDescription: String? {
        switch self {
        case .corrupt(let d): "The data file could not be read (\(d))."
        case .unsupportedVersion(let v): "The data was written by a newer version of Reminders (schema \(v)). It was left untouched."
        }
    }
}

/// JSON-file persistence in a single directory (default: ~/Library/Application Support/Reminders).
/// Writes are atomic (temp file + rename), and rolling backups are kept in `Backups/`.
public final class DatabaseStore {
    public let directory: URL
    public var databaseURL: URL { directory.appendingPathComponent("reminders.json") }
    public var backupsDirectory: URL { directory.appendingPathComponent("Backups", isDirectory: true) }
    public var maxBackups = 20
    private let fm = FileManager.default

    public init(directory: URL = DatabaseStore.defaultDirectory) { self.directory = directory }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reminders", isDirectory: true)
    }

    static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
    static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }

    public func encode(_ db: Database) throws -> Data { try Self.makeEncoder().encode(db) }

    /// Decodes and validates a database file (used for the main file and for restoring backups).
    public static func read(from url: URL) throws -> Database {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw StoreError.corrupt(error.localizedDescription) }
        let db: Database
        do { db = try makeDecoder().decode(Database.self, from: data) }
        catch { throw StoreError.corrupt(String(describing: error)) }
        if db.schemaVersion > Database.currentSchemaVersion { throw StoreError.unsupportedVersion(db.schemaVersion) }
        return db
    }

    public var hasDatabase: Bool { fm.fileExists(atPath: databaseURL.path) }

    /// Returns an empty database if no file exists yet.
    public func load() throws -> Database {
        guard hasDatabase else { return Database() }
        return try Self.read(from: databaseURL)
    }

    public func save(_ db: Database) throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try encode(db).write(to: databaseURL, options: .atomic)
    }

    // MARK: Backups

    @discardableResult
    public func createBackup(of db: Database, date: Date = Date()) throws -> URL {
        try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        var url = backupsDirectory.appendingPathComponent("reminders-\(f.string(from: date)).json")
        var n = 1
        while fm.fileExists(atPath: url.path) {
            url = backupsDirectory.appendingPathComponent("reminders-\(f.string(from: date))-\(n).json"); n += 1
        }
        try encode(db).write(to: url, options: .atomic)
        pruneBackups()
        return url
    }

    public func backups() -> [URL] {
        let urls = (try? fm.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    public func latestBackupDate() -> Date? {
        backups().first.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    }

    private func pruneBackups() {
        for url in backups().dropFirst(maxBackups) { try? fm.removeItem(at: url) }
    }

    /// Moves an unreadable database aside (never deleting it) so a fresh file can be written.
    @discardableResult
    public func quarantineDatabase() -> URL? {
        guard hasDatabase else { return nil }
        let dest = directory.appendingPathComponent("reminders-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        do { try fm.moveItem(at: databaseURL, to: dest); return dest } catch { return nil }
    }

    /// Writes a portable copy of the database to an arbitrary location.
    public func exportBackup(_ db: Database, to url: URL) throws { try encode(db).write(to: url, options: .atomic) }
}
