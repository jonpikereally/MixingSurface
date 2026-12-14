import Foundation
import Network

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
    enum State: Equatable { case off, connecting, up }

    var onUp: () -> Void = {}
    var onDown: () -> Void = {}
    var onBytes: ([UInt8]) -> Void = { _ in }
    var onProblem: (AppError) -> Void = { _ in }

    private(set) var state = State.off
    private(set) var host = ""
    private var portNumber = MixerLink.port
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "mixer-link")
    private var outbox = Outbox()
    private var flushing = false
    private var retry: DispatchWorkItem?
    private var giveUp: DispatchWorkItem?
    private var failures = 0
    private var upAt: TimeInterval = 0
    /// Connections in a row that the mixer closed within three seconds.
    private var quickDrops = 0

    static func isAddress(_ s: String) -> Bool { IPv4Address(s) != nil }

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
            c.stateUpdateHandler = nil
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
        guard let port = NWEndpoint.Port(rawValue: portNumber) else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                  // a fader can't wait for a full packet
        tcp.connectionTimeout = 4
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let c = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: nil, tcp: tcp))
        connection = c
        state = .connecting
        c.stateUpdateHandler = { [weak self, weak c] s in
            DispatchQueue.main.async {
                guard let self, let c, c === self.connection else { return }
                self.changed(s, c)
            }
        }
        c.start(queue: queue)
        // .waiting can last for ever (mixer off, cable out), so don't rely on it ending.
        let w = DispatchWorkItem { [weak self, weak c] in
            guard let self, let c, c === self.connection, self.state != .up else { return }
            self.failed(c, "no answer within 5 seconds")
        }
        giveUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }

    private func changed(_ s: NWConnection.State, _ c: NWConnection) {
        switch s {
        case .ready:
            giveUp?.cancel(); giveUp = nil
            state = .up
            upAt = ProcessInfo.processInfo.systemUptime
            receive(c)
            onUp()
        case .waiting(let e): failed(c, e.localizedDescription)
        case .failed(let e):
            if state == .up { lost(e.localizedDescription) } else { failed(c, e.localizedDescription) }
        default: break
        }
    }

    private func failed(_ c: NWConnection, _ why: String) {
        let denied = c.currentPath?.unsatisfiedReason == .localNetworkDenied
        drop()
        failures += 1
        // One failed try is normal while the mixer boots.
        if denied { onProblem(AppError(.localNetworkDenied, why)) }
        else if failures >= 2 { onProblem(AppError(.mixerUnreachable, "\(host):\(portNumber): \(why)")) }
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

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self, weak c] data, _, done, error in
            DispatchQueue.main.async {
                guard let self, let c, c === self.connection else { return }
                if let data, !data.isEmpty { self.onBytes([UInt8](data)) }
                guard c === self.connection else { return }
                if done || error != nil { self.lost(error?.localizedDescription ?? "the mixer closed the connection") }
                else { self.receive(c) }
            }
        }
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
        let data = Data(outbox.take(64).flatMap { $0 })
        c.send(content: data, completion: .contentProcessed { _ in })   // a failure also ends the connection
        if !outbox.isEmpty {
            flushing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.flush() }
        }
    }
}
