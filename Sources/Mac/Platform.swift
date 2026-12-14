import Foundation

/// What differs between the Mac app and the Raspberry Pi. Sources/Pi has the other one.
enum Platform {
    static let computer = "Mac", system = "macOS"
    static var data: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MixingSurface", isDirectory: true)
    }
    static var log: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MixingSurface.log")
    }
}
