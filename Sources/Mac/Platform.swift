import Foundation

/// What differs between the Mac app and the Raspberry Pi. Sources/Pi has the other one.
enum Platform {
    static let computer = "Mac", system = "macOS"
    /// MS_FOLDER moves all of it, for the tests: they mustn't read or change the real settings.
    private static var testing: URL? { ProcessInfo.processInfo.environment["MS_FOLDER"].map { URL(fileURLWithPath: $0, isDirectory: true) } }
    static var data: URL {
        testing ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MixingSurface", isDirectory: true)
    }
    static var log: URL {
        testing?.appendingPathComponent("MixingSurface.log") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MixingSurface.log")
    }
}
