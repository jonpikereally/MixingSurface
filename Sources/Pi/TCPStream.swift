import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// One TCP connection, on plain sockets. Sources/Mac/TCPStream.swift does the
/// same with Apple's Network framework, and the tests run against both.
///
/// Everything happens on the main thread and nothing here waits. `onEnd` comes
/// at most once, and nothing comes after it or after `cancel()`.
final class TCPStream {
    struct End { let why: String, denied: Bool }

    var onReady: () -> Void = {}
    var onBytes: ([UInt8]) -> Void = { _ in }
    var onEnd: (End) -> Void = { _ in }
    let isDenied = false                    // only macOS does that

    static let timeout: TimeInterval = 4
    /// The mixer stopped taking anything in. A level kept this long is worse than none.
    static let mostWaiting = 1 << 18

    private let host: String, port: UInt16, keepAlive: Bool
    private var fd: Int32 = -1
    private var reading: DispatchSourceRead?, writing: DispatchSourceWrite?
    private var waiting: [UInt8] = []
    private var ready = false, over = false
    private var giveUp: DispatchWorkItem?
    private var buffer = [UInt8](repeating: 0, count: 65536)

    init(host: String, port: UInt16, keepAlive: Bool) { self.host = host; self.port = port; self.keepAlive = keepAlive }
    deinit { close() }

    func start() {
        // Never from inside start(): whoever called it isn't expecting an answer yet.
        func fail(_ why: String) { DispatchQueue.main.async { [weak self] in self?.end(why) } }
        guard let number = Net.number(host), port != 0 else { return fail("not an address") }
        fd = Net.socket(stream: true)
        guard fd >= 0 else { return fail(Net.why(errno)) }
        Net.dontBlock(fd)
        Net.set(fd, Int32(IPPROTO_TCP), TCP_NODELAY, 1)         // a fader can't wait for a full packet
        if keepAlive {
            Net.set(fd, SOL_SOCKET, SO_KEEPALIVE, 1)
            #if canImport(Darwin)
            Net.set(fd, IPPROTO_TCP, TCP_KEEPALIVE, 5)
            #else
            Net.set(fd, Int32(IPPROTO_TCP), TCP_KEEPIDLE, 5)
            #endif
        }
        #if canImport(Darwin)
        Net.set(fd, SOL_SOCKET, SO_NOSIGPIPE, 1)
        #endif
        var to = Net.address(number, port)
        let r = withUnsafePointer(to: &to) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard r == 0 || errno == EINPROGRESS else { return fail(Net.why(errno)) }
        whenWritable()
        let w = DispatchWorkItem { [weak self] in self?.end("no answer within \(Int(Self.timeout)) seconds") }
        giveUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout, execute: w)
    }

    func cancel() { over = true; close() }

    func send(_ bytes: [UInt8]) {
        guard ready, !over else { return }
        waiting += bytes
        if waiting.count > Self.mostWaiting { return later("the mixer stopped taking messages") }
        if writing == nil { flush() }
    }

    /// Each source has its own copy of the socket to close, because a source
    /// must let go of it before it's closed.
    private func whenWritable() {
        let copy = dup(fd)
        guard copy >= 0 else { return later(Net.why(errno)) }
        let s = DispatchSource.makeWriteSource(fileDescriptor: copy, queue: .main)
        s.setEventHandler { [weak self] in
            guard let self, !self.over else { return }
            self.writing?.cancel(); self.writing = nil
            if self.ready { self.flush() } else { self.connected() }
        }
        s.setCancelHandler { Net.close(copy) }
        writing = s
        s.resume()
    }

    private func connected() {
        var problem: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &problem, &size) == 0 else { return end(Net.why(errno)) }
        guard problem == 0 else { return end(Net.why(problem)) }
        giveUp?.cancel(); giveUp = nil
        let mine = fd
        let s = DispatchSource.makeReadSource(fileDescriptor: mine, queue: .main)
        s.setEventHandler { [weak self] in self?.read() }
        s.setCancelHandler { Net.close(mine) }
        reading = s
        ready = true
        s.resume()
        onReady()
    }

    private func read() {
        guard !over else { return }
        let n = recv(fd, &buffer, buffer.count, 0)
        if n > 0 { onBytes(Array(buffer[..<n])) }
        else if n == 0 { end("the mixer closed the connection") }
        else if errno != EAGAIN, errno != EINTR { end(Net.why(errno)) }
    }

    private func flush() {
        while !waiting.isEmpty {
            #if canImport(Darwin)
            let n = waiting.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            #elseif canImport(Glibc)
            let n = waiting.withUnsafeBytes { Glibc.send(fd, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
            #else
            let n = waiting.withUnsafeBytes { Musl.send(fd, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
            #endif
            if n > 0 { waiting.removeFirst(n) }
            else if errno == EAGAIN { return whenWritable() }
            else if errno != EINTR { return later(Net.why(errno)) }
        }
    }

    /// For problems found while the app is in the middle of sending something.
    private func later(_ why: String) { DispatchQueue.main.async { [weak self] in self?.end(why) } }

    private func end(_ why: String) {
        guard !over else { return }
        cancel()
        onEnd(End(why: why, denied: false))
    }

    private func close() {
        giveUp?.cancel(); giveUp = nil
        writing?.cancel(); writing = nil
        guard fd >= 0 else { return }
        _ = shutdown(fd, Int32(SHUT_RDWR))      // tells the mixer now, whichever copy closes last
        if let reading { reading.cancel() } else { Net.close(fd) }
        reading = nil; fd = -1
    }
}
