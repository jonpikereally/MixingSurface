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

    private let host: String, port: UInt16, keepAlive: Bool, from: UInt16
    private var fd: Int32 = -1
    private var reading: DispatchSourceRead?, writing: DispatchSourceWrite?
    private var waiting: [UInt8] = []
    private var ready = false, over = false
    private var giveUp: DispatchWorkItem?
    private var buffer = [UInt8](repeating: 0, count: 65536)

    /// `from`: the port on this end, when it should be the same one every time.
    /// With the power cut, the mixer isn't told, keeps the old connection and turns
    /// the new one away (minutes, on a real SQ-Rack). But a new call from the same
    /// port doesn't fit the old connection, so the mixer's system asks about it,
    /// hears that it's gone and drops it at once (RFC 9293, 3.5.1).
    init(host: String, port: UInt16, keepAlive: Bool, from: UInt16 = 0) {
        self.host = host; self.port = port; self.keepAlive = keepAlive; self.from = from
    }
    deinit { close() }

    func start() {
        // Never from inside start(): whoever called it isn't expecting an answer yet.
        func fail(_ why: String) { DispatchQueue.main.async { [weak self] in self?.end(why) } }
        guard let number = Net.number(host), port != 0 else { return fail("not an address") }
        var problem = call(number, from: from)
        if problem != 0, from != 0 {                            // that port is taken: any other will do
            if fd >= 0 { Net.close(fd) }
            problem = call(number, from: 0)
        }
        guard problem == 0 else { return fail(Net.why(problem)) }
        whenWritable()
        let w = DispatchWorkItem { [weak self] in self?.end("no answer within \(Int(Self.timeout)) seconds") }
        giveUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout, execute: w)
    }

    /// 0 when it's on its way, otherwise the error.
    private func call(_ number: UInt32, from: UInt16) -> Int32 {
        fd = Net.socket(stream: true)
        guard fd >= 0 else { return errno }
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
        if from != 0 {
            Net.set(fd, SOL_SOCKET, SO_REUSEADDR, 1)
            guard Net.with(Net.address(0, from), { bind(fd, $0, $1) }) == 0 else { return errno }
        }
        return Net.with(Net.address(number, port)) { connect(fd, $0, $1) } == 0 || errno == EINPROGRESS ? 0 : errno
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
        // Both tell the mixer now, whichever copy closes last.
        #if !canImport(Darwin)
        if from != 0 {                          // and this frees the port now, where a goodbye could hold it for a minute
            var nowhere = sockaddr_in()
            nowhere.sin_family = sa_family_t(AF_UNSPEC)
            _ = Net.with(nowhere) { connect(fd, $0, $1) }
        }
        #endif
        _ = shutdown(fd, Int32(SHUT_RDWR))
        if let reading { reading.cancel() } else { Net.close(fd) }
        reading = nil; fd = -1
    }
}
