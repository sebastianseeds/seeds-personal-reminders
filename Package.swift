// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Reminders",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Reminders", targets: ["RemindersApp"]),
        .library(name: "RemindersCore", targets: ["RemindersCore"]),
    ],
    targets: [
        .target(name: "RemindersCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "RemindersApp", dependencies: ["RemindersCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RemindersCoreTests", dependencies: ["RemindersCore"],
                    resources: [.copy("Fixtures")],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
