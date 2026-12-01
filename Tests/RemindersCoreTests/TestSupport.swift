import Foundation
import XCTest
@testable import RemindersCore

enum TestEnv {
    static func calendar(_ tz: String = "America/New_York") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        c.firstWeekday = 2
        return c
    }
    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, cal: Calendar = calendar()) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    static func fixture(_ name: String) throws -> String {
        let url = Bundle.module.url(forResource: name, withExtension: "md", subdirectory: "Fixtures")!
        return try String(contentsOf: url, encoding: .utf8)
    }
    static func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("reminders-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
