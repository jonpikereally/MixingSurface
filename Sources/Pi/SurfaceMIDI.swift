import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The X-Touch Extender over USB, through the kernel's own MIDI files
/// (/dev/snd/midiC1D0 and so on), so no library is needed. Same job as the
/// Mac's CoreMIDI version, and everything happens on the main thread.
final class SurfaceMIDI {
    struct Port: Equatable { let name: String, path: String }

    var onBytes: ([UInt8]) -> Void = { _ in }
    var onConnectionChange: () -> Void = {}
    var onSendError: (AppError) -> Void = { _ in }

    /// Use the port with exactly this name; nil finds the selected surface by itself.
    var exactName: String? { didSet { if exactName != oldValue, watch != nil { rescan() } } }
    var surfaceModel: SurfaceModel = .xTouchExtender { didSet { if surfaceModel != oldValue, watch != nil { rescan() } } }
    private(set) var portName: String?
    var isConnected: Bool { fd >= 0 }

    private var fd: Int32 = -1, path = ""
    private var reading: DispatchSourceRead?
    private var outbox = Outbox(), rest: [UInt8] = []
    private var pump: Timer?, watch: Timer?
    private var failures = 0

    /// Changed by the tests, which have no sound card.
    static var ports: () -> [Port] = { found() }
    static var openPort: (String) -> Int32 = { open($0, O_RDWR | O_NONBLOCK | O_CLOEXEC) }
    static var lookEvery: TimeInterval = 1

    func start() throws {
        rescan()
        watch = Timer.common(Self.lookEvery) { [weak self] in self?.rescan() }      // plugged in or pulled out
    }

    static func found() -> [Port] {
        let cards = (try? String(contentsOfFile: "/proc/asound/cards", encoding: .utf8)) ?? ""
        return list(cards: cards, devices: (try? FileManager.default.contentsOfDirectory(atPath: "/dev/snd")) ?? [])
    }

    /// `cards` has two lines for each card; the first is " 1 [XTouchExt      ]: USB-Audio - X-Touch-Ext".
    static func list(cards: String, devices: [String]) -> [Port] {
        var names: [Int: String] = [:]
        for line in cards.split(separator: "\n") {
            guard let open = line.firstIndex(of: "["), let n = Int(line[..<open].trimmingCharacters(in: .whitespaces)),
                  let dash = line.range(of: " - ") else { continue }
            names[n] = line[dash.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        let all: [(card: Int, device: Int, file: String)] = devices.compactMap { f in
            guard f.hasPrefix("midiC") else { return nil }
            let n = f.dropFirst(5).split(separator: "D", omittingEmptySubsequences: false).map { Int($0) }
            guard n.count == 2, let c = n[0], let d = n[1] else { return nil }
            return (c, d, f)
        }.sorted { ($0.card, $0.device) < ($1.card, $1.device) }
        var used: [String: Int] = [:]
        return all.map { p in
            // Two ports of one thing, or two of the same thing, still need different names.
            let name = names[p.card] ?? "MIDI \(p.card)", n = (used[name] ?? 0) + 1
            used[name] = n
            return Port(name: n == 1 ? name : "\(name) \(n)", path: "/dev/snd/" + p.file)
        }
    }
    static func portNames() -> [String] { ports().map(\.name) }

    func rescan() {
        let all = Self.ports(), wanted = exactName ?? Self.pick(all.map(\.name), for: surfaceModel)
        let port = all.first { $0.name == wanted }
        if isConnected {
            if port?.path == path { return }
            drop()
        }
        guard let port else { failures = 0; return }
        let f = Self.openPort(port.path)
        guard f >= 0 else {
            let why = errno
            failures += 1                       // it may not be ready in the first second
            if failures == 3 { onSendError(AppError(why == EACCES ? .midiFailed : .extenderSendFailed, "\(port.path): \(Net.why(why))")) }
            return
        }
        failures = 0
        fd = f; path = port.path; portName = port.name
        let s = DispatchSource.makeReadSource(fileDescriptor: f, queue: .main)
        s.setEventHandler { [weak self] in self?.read() }
        s.setCancelHandler { Net.close(f) }
        reading = s
        s.resume()
        onConnectionChange()
    }

    func reconnect() { drop(); rescan() }

    private func drop() {
        guard isConnected else { return }
        fd = -1; path = ""; portName = nil
        reading?.cancel(); reading = nil        // closes it
        pump?.invalidate(); pump = nil
        outbox.clear(); rest = []
        onConnectionChange()
    }

    private func read() {
        guard isConnected else { return }
        var b = [UInt8](repeating: 0, count: 1024)
        #if canImport(Darwin)
        let n = Darwin.read(fd, &b, b.count)
        #elseif canImport(Glibc)
        let n = Glibc.read(fd, &b, b.count)
        #else
        let n = Musl.read(fd, &b, b.count)
        #endif
        if n > 0 { onBytes(Array(b[..<n])) }
        else if n == 0 || errno != EAGAIN && errno != EINTR { drop() }      // the cable's out; `watch` finds it again
    }

    func send(_ bytes: [UInt8], key: String) {
        guard isConnected else { return }
        outbox.add(bytes, key: key)
        startPump()
    }

    func sendNow(_ bytes: [UInt8]) {
        guard isConnected, bytes.count <= 256 else { return }
        rest += bytes
        flush()
        if !rest.isEmpty { startPump() }
    }

    /// Before quitting: the Extender may still be taking in the last messages.
    var isSending: Bool { isConnected && !(rest.isEmpty && outbox.isEmpty) }

    private func startPump() {
        guard pump == nil else { return }
        sendSome()
        guard isConnected else { return }
        pump = Timer.common(0.005) { [weak self] in self?.sendSome() }
    }
    /// What didn't fit goes first. Newer levels wait in the outbox, where they replace older ones.
    private func sendSome() {
        guard isSending else { pump?.invalidate(); pump = nil; return }
        flush()
        guard rest.isEmpty else { return }
        for m in outbox.take(6) where m.count <= 256 { rest += m }
        flush()
    }
    private func flush() {
        while isConnected, !rest.isEmpty {
            #if canImport(Darwin)
            let n = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            #elseif canImport(Glibc)
            let n = rest.withUnsafeBytes { Glibc.write(fd, $0.baseAddress, $0.count) }
            #else
            let n = rest.withUnsafeBytes { Musl.write(fd, $0.baseAddress, $0.count) }
            #endif
            if n > 0 { rest.removeFirst(n) }
            else if n == 0 || errno == EAGAIN { return }
            else if errno != EINTR { return drop() }
        }
    }
}
