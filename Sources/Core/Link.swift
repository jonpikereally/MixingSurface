import Foundation

/// Waiting messages, oldest first. A message with a key replaces a waiting one
/// with the same key, so a fast fader move sends its newest level only.
struct Outbox {
    private(set) var items: [(key: String?, bytes: [UInt8])] = []
    var isEmpty: Bool { items.isEmpty }
    mutating func add(_ bytes: [UInt8], key: String?) {
        if let key, let i = items.firstIndex(where: { $0.key == key }) { items[i].bytes = bytes } else { items.append((key, bytes)) }
    }
    mutating func take(_ n: Int) -> [[UInt8]] {
        let out = items.prefix(n).map(\.bytes)
        items.removeFirst(min(n, items.count))
        return Array(out)
    }
    mutating func clear() { items = [] }
}

/// MIDI over TCP to the mixer (port 51325 in both the SQ and CQ documents).
/// Callbacks arrive on the main thread; network work stays off it.
final class MixerLink {
    static let port: UInt16 = 51325
    /// The app's own end, the same every time (Pi/TCPStream.swift says why).
    /// Below the numbers computers give out themselves.
    static let ownPort: UInt16 = 21325
    enum State: Equatable { case off, connecting, up }

    var onUp: () -> Void = {}
    var onDown: () -> Void = {}
    var onBytes: ([UInt8]) -> Void = { _ in }
    var onProblem: (AppError) -> Void = { _ in }

    /// `ownPort`, for the one link that stays. 0 is any, so a probe can run beside it.
    var from: UInt16 = 0
    private(set) var state = State.off
    private(set) var host = ""
    private var portNumber = MixerLink.port
    private var connection: TCPStream?
    private var outbox = Outbox()
    private var flushing = false
    private var retry: DispatchWorkItem?
    private var giveUp: DispatchWorkItem?
    private var failures = 0
    private var upAt: TimeInterval = 0
    /// Connections in a row that the mixer closed within three seconds.
    private var quickDrops = 0

    static func isAddress(_ s: String) -> Bool { Net.number(s) != nil }

    func start(host: String, port: UInt16 = MixerLink.port) {
        stop()
        self.host = host
        portNumber = port
        failures = 0; quickDrops = 0
        guard Self.isAddress(host) else { onProblem(AppError(.badAddress, host)); return }
        connect()
    }

    func stop() {
        retry?.cancel(); retry = nil
        drop()
        state = .off
    }

    /// Close this connection and try again, for a mixer that stopped answering.
    func restart(after delay: TimeInterval = 0.5) {
        guard state != .off else { return }
        drop()
        again(in: delay)
    }

    private func drop() {
        giveUp?.cancel(); giveUp = nil
        let wasUp = state == .up
        if let c = connection {
            connection = nil
            c.cancel()
        }
        outbox.clear()
        state = .connecting
        if wasUp { onDown() }
    }

    private func again(in delay: TimeInterval) {
        retry?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.connect() }
        retry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func connect() {
        retry = nil
        let c = TCPStream(host: host, port: portNumber, keepAlive: true, from: from)
        connection = c
        state = .connecting
        c.onReady = { [weak self, weak c] in
            guard let self, let c, c === self.connection else { return }
            self.giveUp?.cancel(); self.giveUp = nil
            self.state = .up
            self.upAt = ProcessInfo.processInfo.systemUptime
            self.onUp()
        }
        c.onBytes = { [weak self, weak c] in
            guard let self, let c, c === self.connection else { return }
            self.onBytes($0)
        }
        c.onEnd = { [weak self, weak c] end in
            guard let self, let c, c === self.connection else { return }
            if self.state == .up { self.lost(end.why) } else { self.failed(end) }
        }
        c.start()
        // Connecting can last for ever (mixer off, cable out), so don't rely on it ending.
        let w = DispatchWorkItem { [weak self, weak c] in
            guard let self, let c, c === self.connection, self.state != .up else { return }
            self.failed(TCPStream.End(why: "no answer within 5 seconds", denied: c.isDenied))
        }
        giveUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }

    private func failed(_ end: TCPStream.End) {
        drop()
        failures += 1
        // One failed try is normal while the mixer boots.
        if end.denied { onProblem(AppError(.localNetworkDenied, end.why)) }
        else if let off = MixerFinder.offNetwork(host) { onProblem(AppError(.offNetwork, "\(host): \(off)")) }
        else if failures >= 2 { onProblem(AppError(.mixerUnreachable, "\(host):\(portNumber): \(end.why)")) }
        again(in: min(Double(failures), 5))
    }

    private func lost(_ why: String) {
        let lasted = ProcessInfo.processInfo.systemUptime - upAt
        drop()
        failures = 0
        quickDrops = lasted < 3 ? quickDrops + 1 : 0
        if quickDrops >= 3 {
            onProblem(AppError(.mixerBusy, "\(host):\(portNumber) closed \(quickDrops) connections within 3 seconds each: \(why)"))
            again(in: 15)                   // don't fight another app for the mixer
        } else { again(in: 1) }
    }

    func send(_ bytes: [UInt8], key: String? = nil) {
        guard state == .up else { return }
        outbox.add(bytes, key: key)
        guard !flushing else { return }
        flushing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushing = false
        guard state == .up, let c = connection, !outbox.isEmpty else { return }
        c.send(outbox.take(64).flatMap { $0 })          // a failure also ends the connection
        if !outbox.isEmpty {
            flushing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.flush() }
        }
    }
}
