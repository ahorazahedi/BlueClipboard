import AppKit

/// Where the app keeps its data. Setting BLUECLIPBOARD_TEST_PROFILE gives a separate
/// pasteboard, settings and storage, so tests never touch the real clipboard.
enum Profile {
    static let test = ProcessInfo.processInfo.environment["BLUECLIPBOARD_TEST_PROFILE"]

    static var pasteboard: NSPasteboard { test.map { NSPasteboard(name: .init("BlueClipboard.\($0)")) } ?? .general }
    static var defaults: UserDefaults { test.flatMap { UserDefaults(suiteName: "BlueClipboard.\($0)") } ?? .standard }
    static var directory: URL {
        URL.applicationSupportDirectory.appendingPathComponent(test.map { "BlueClipboard-\($0)" } ?? "BlueClipboard")
    }
}
