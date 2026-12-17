import Foundation
import Network

/// One TCP connection, on Apple's Network framework. Sources/Pi/TCPStream.swift
/// does the same with plain sockets, and the tests run against both.
///
/// Callbacks arrive on the main thread; network work stays off it. `onEnd`
/// comes at most once, and nothing comes after it or after `cancel()`.
final class TCPStream {
    /// `denied`: macOS is keeping the app off the local network.
    struct End { let why: String, denied: Bool }

    var onReady: () -> Void = {}
    var onBytes: ([UInt8]) -> Void = { _ in }
    var onEnd: (End) -> Void = { _ in }

    private let connection: NWConnection?
    private let queue = DispatchQueue(label: "tcp-stream")
    private var over = false
    var isDenied: Bool { connection?.currentPath?.unsatisfiedReason == .localNetworkDenied }

    /// `from` is for the Raspberry Pi, which loses its power without warning.
    init(host: String, port: UInt16, keepAlive: Bool, from: UInt16 = 0) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                  // a fader can't wait for a full packet
        tcp.connectionTimeout = 4
        if keepAlive { tcp.enableKeepalive = true; tcp.keepaliveIdle = 5 }
        connection = NWEndpoint.Port(rawValue: port).map {
            NWConnection(host: NWEndpoint.Host(host), port: $0, using: NWParameters(tls: nil, tcp: tcp))
        }
    }
    deinit { connection?.cancel() }

    func start() {
        guard let connection else { DispatchQueue.main.async { [weak self] in self?.end("no such port") }; return }
        connection.stateUpdateHandler = { [weak self] s in
            DispatchQueue.main.async {
                guard let self, !self.over else { return }
                switch s {
                case .ready: self.receive(); self.onReady()
                case .waiting(let e), .failed(let e): self.end(e.localizedDescription)
                default: break
                }
            }
        }
        connection.start(queue: queue)
    }

    func cancel() {
        over = true
        connection?.stateUpdateHandler = nil
        connection?.cancel()
    }

    func send(_ bytes: [UInt8]) {
        guard !over else { return }
        connection?.send(content: Data(bytes), completion: .contentProcessed { _ in })      // a failure also ends the connection
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            DispatchQueue.main.async {
                guard let self, !self.over else { return }
                if let data, !data.isEmpty { self.onBytes([UInt8](data)) }
                guard !self.over else { return }
                if done || error != nil { self.end(error?.localizedDescription ?? "the mixer closed the connection") }
                else { self.receive() }
            }
        }
    }

    private func end(_ why: String) {
        guard !over else { return }
        let e = End(why: why, denied: isDenied)
        cancel()
        onEnd(e)
    }
}
