import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Saving that a crash or a power cut can't leave half done: written beside the
/// old file and pushed out to the disk, then swapped in.
enum SafeFile {
    static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = url.appendingPathExtension("new")
        try data.write(to: new)
        try flush(new.path)
        guard rename(new.path, url.path) == 0 else { throw failure() }
        try? flush(folder.path)                 // the swap itself; not every file system can
    }

    /// Saving waits for the disk, and a memory card can take its time. The faders
    /// can't, so it happens off the main thread: one at a time, in order. `done`
    /// is back on the main thread.
    static func later<T>(_ work: @escaping () throws -> T, done: @escaping (Result<T, Error>) -> Void) {
        queue.async {
            let r = Result { try work() }
            DispatchQueue.main.async { done(r) }
        }
    }
    /// Waits for what's still being saved: before reading it back, and before quitting.
    static func finish() { queue.sync {} }
    private static let queue = DispatchQueue(label: "saving", qos: .userInitiated)

    private static func flush(_ path: String) throws {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw failure() }
        defer { Net.close(fd) }
        guard fsync(fd) == 0 else { throw failure() }
    }
    private static func failure() -> Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    /// Keeps a file that couldn't be read, so saving a new one doesn't destroy it.
    static func setAside(_ url: URL) {
        let old = url.deletingPathExtension().appendingPathExtension("unreadable.json")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }
}
