import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The X-Touch Extender over Ethernet, without the computer's own network MIDI.
///
/// The Extender speaks RTP-MIDI (RFC 6295) with Apple's way of starting a
/// session. In its SLAVE role it waits to be invited, so this invites it,
/// keeps checking that it's there, and invites it again when it comes back.
/// Everything here runs on the main thread, and nothing waits.
final class NetworkExtender {
    /// "192.168.1.60", or "192.168.1.60:5004" when its port was changed.
    struct Place: Equatable {
        let address: UInt32, port: UInt16
        static let usualPort: UInt16 = 5004
        init?(_ text: String) {
            let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
            guard let first = parts.first, parts.count <= 2, let a = Net.number(String(first)), a != 0 else { return nil }
            var p = Self.usualPort
            if parts.count == 2 {
                guard let n = UInt16(parts[1]), n > 0, n < .max else { return nil }      // MIDI uses the port after it
                p = n
            }
            address = a; port = p
        }
    }

    var onBytes: ([UInt8]) -> Void = { _ in }
    var onConnectionChange: () -> Void = {}
    private(set) var isConnected = false
    /// Why it isn't connected, for the error details.
    private(set) var why = "not started"

    private enum Step { case off, control, data, clock, joined }
    private var step = Step.off
    private var place: Place?
    private var control: Int32 = -1, data: Int32 = -1
    private var readers: [DispatchSourceRead] = []
    private var ticker: Timer?, pump: Timer?
    private var outbox = Outbox()
    private var me: UInt32 = 0, them: UInt32 = 0, token: UInt32 = 0
    private var sequence: UInt16 = 0, heardSequence: UInt16?, confirmed: UInt16?
    private var stepBegan: TimeInterval = 0, asked: TimeInterval = 0, heard: TimeInterval = 0, notBefore: TimeInterval = 0
    private var held: Set<[UInt8]> = []
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    /// Ten thousand a second, as this protocol counts.
    private var ticks: UInt64 { UInt64(now * 10_000) }

    /// Changed by the tests.
    static var askEvery: TimeInterval = 1, checkEvery: TimeInterval = 1.5, lostAfter: TimeInterval = 5
    private static let stepLimit: TimeInterval = 3

    deinit { for r in readers { r.cancel() } }

    func start(_ p: Place) {
        stop()
        place = p
        why = "no answer"
        ticker = Timer.common(min(0.25, Self.askEvery / 2)) { [weak self] in self?.tick() }
        invite()
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        leave(telling: true)
        place = nil
        why = "not started"
    }

    /// Menu "Reconnect".
    func reconnect() { if let p = place { start(p) } }

    // MARK: Joining

    private func invite() {
        guard place != nil else { return }
        closeSockets()
        guard openSockets() else { why = "no free ports: \(Net.why(errno))"; notBefore = now + 3; return }
        me = .random(in: 1 ... .max); token = .random(in: 1 ... .max); them = 0
        sequence = .random(in: 0 ... .max); heardSequence = nil; confirmed = nil
        go(.control)
    }

    private func go(_ s: Step) { step = s; stepBegan = now; ask() }

    /// Sends what this step is waiting for an answer to. Packets get lost, so it's repeated.
    private func ask() {
        asked = now
        switch step {
        case .off: break
        case .control: tell("IN", on: control)
        case .data: tell("IN", on: data)
        case .clock, .joined:
            transmit([0xFF, 0xFF] + Array("CK".utf8) + Self.four(me) + [0, 0, 0, 0] + Self.eight(ticks) + Self.eight(0) + Self.eight(0), on: data)
        }
    }

    private func tick() {
        switch step {
        case .off:
            if now >= notBefore { invite() }
        case .control:
            if now - asked >= Self.askEvery { ask() }
        case .data, .clock:
            if now - stepBegan > Self.stepLimit { lost("it answered, then stopped") }
            else if now - asked >= Self.askEvery { ask() }
        case .joined:
            if now - heard > Self.lostAfter { return lost("it stopped answering") }
            if now - asked >= Self.checkEvery { ask() }
            if let s = heardSequence, s != confirmed {          // so it can forget what it sent
                confirmed = s
                transmit([0xFF, 0xFF] + Array("RS".utf8) + Self.four(me) + Self.two(s) + [0, 0], on: control)
            }
        }
    }

    private func lost(_ reason: String, retry: TimeInterval = 0) {
        why = reason
        notBefore = now + retry
        leave(telling: true)
    }

    private func leave(telling: Bool) {
        if telling, step != .off { tell("BY", on: control) }
        closeSockets()
        step = .off
        pump?.invalidate(); pump = nil
        outbox.clear()
        held = []
        guard isConnected else { return }
        isConnected = false
        onConnectionChange()
    }

    // MARK: What arrives

    private func received(_ b: [UInt8], onData: Bool) {
        guard b.count >= 12 else { return }
        if b[0] == 0xFF, b[1] == 0xFF { return command(b, onData: onData) }
        guard onData, b[0] & 0xC0 == 0x80, b[1] & 0x7F == 0x61, Self.number(b, 8) == them, step == .joined else { return }
        heard = now
        let s = UInt16(b[2]) << 8 | UInt16(b[3])
        if let last = heardSequence {
            let ahead = Int(Int16(bitPattern: s &- last))
            if ahead <= 0, ahead > -100 { return }              // a copy, or too late to matter
            if ahead != 1 { letGo() }
        }
        heardSequence = s
        var all: [UInt8] = []
        for m in Self.messages(in: b) {
            if m.count == 3, m[0] & 0xE0 == 0x80 {
                let key = [m[0] & 0x0F, m[1]]
                if m[0] & 0x10 != 0, m[2] > 0 { held.insert(key) } else { held.remove(key) }
            }
            all += m
        }
        if !all.isEmpty { onBytes(all) }
    }

    /// A packet went missing, and it may have held a finger lifting. A fader
    /// that counts as touched for ever wouldn't follow the mixer any more.
    private func letGo() {
        let keys = held
        held = []
        for k in keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) { onBytes([0x80 | k[0], k[1], 0]) }
    }

    private func command(_ b: [UInt8], onData: Bool) {
        switch String(decoding: b[2..<4], as: UTF8.self) {
        case "OK":
            guard b.count >= 16, Self.number(b, 8) == token else { return }
            if step == .control, !onData { them = Self.number(b, 12); go(.data) }
            else if step == .data, onData { go(.clock) }
        case "NO":
            guard Self.number(b, 8) == token, step == .control || step == .data else { return }
            lost("it refused; something else may be connected to it", retry: 3)
        case "BY":
            guard b.count >= 16, them != 0, Self.number(b, 12) == them, step != .control else { return }
            lost("it ended the connection", retry: 1)
        case "CK":
            guard onData, b.count >= 36, Self.number(b, 4) == them, step == .clock || step == .joined else { return }
            heard = now
            let start = [0xFF, 0xFF] + Array("CK".utf8) + Self.four(me)
            if b[8] == 0 { transmit(start + [1, 0, 0, 0] + b[12..<20] + Self.eight(ticks) + Self.eight(0), on: data) }
            guard b[8] == 1 else { return }
            transmit(start + [2, 0, 0, 0] + b[12..<28] + Self.eight(ticks), on: data)
            guard step == .clock else { return }
            step = .joined
            isConnected = true
            why = ""
            onConnectionChange()
        default: break
        }
    }

    /// The MIDI messages in one packet, each with its own status byte. The
    /// recovery journal that follows them is skipped.
    static func messages(in b: [UInt8]) -> [[UInt8]] {
        var i = 12 + 4 * Int(b[0] & 0x0F)
        if b[0] & 0x10 != 0 {                                   // a header extension
            guard b.count >= i + 4 else { return [] }
            i += 4 + 4 * (Int(b[i + 2]) << 8 | Int(b[i + 3]))
        }
        guard b.count > i else { return [] }
        let flags = b[i]
        var length = Int(flags & 0x0F)
        i += 1
        if flags & 0x80 != 0 {
            guard b.count > i else { return [] }
            length = length << 8 | Int(b[i]); i += 1
        }
        guard b.count >= i + length else { return [] }
        let end = i + length
        var out: [[UInt8]] = [], status: UInt8 = 0, timed = flags & 0x20 != 0
        while i < end {
            if timed {                                          // a delay before it: up to 4 bytes
                var n = 0
                while i < end, n < 4 { n += 1; i += 1; if b[i - 1] & 0x80 == 0 { break } }
                guard i < end else { break }
            }
            timed = true
            if b[i] == 0xF0 || b[i] == 0xF7 {                   // SysEx, whole or a piece of it
                var m: [UInt8] = b[i] == 0xF0 ? [0xF0] : []
                i += 1
                while i < end, b[i] < 0x80 { m.append(b[i]); i += 1 }
                if i < end { if b[i] == 0xF7 { m.append(0xF7) }; i += 1 }
                if !m.isEmpty { out.append(m) }
                status = 0
                continue
            }
            if b[i] >= 0x80 { status = b[i]; i += 1 }
            let count: Int
            switch status {
            case 0x80..<0xC0, 0xE0..<0xF0, 0xF2: count = 2
            case 0xC0..<0xE0, 0xF1, 0xF3: count = 1
            case 0xF4...: count = 0
            default: return out                                 // data without a status: nothing after it makes sense
            }
            guard i + count <= end, b[i..<i + count].allSatisfy({ $0 < 0x80 }) else { return out }
            out.append([status] + b[i..<i + count])
            i += count
            if status >= 0xF0 { status = 0 }
        }
        return out
    }

    // MARK: Sending

    func send(_ bytes: [UInt8], key: String) {
        guard isConnected else { return }
        outbox.add(bytes, key: key)
        guard pump == nil else { return }
        sendSome()
        pump = Timer.common(0.005) { [weak self] in self?.sendSome() }
    }

    private func sendSome() {
        guard !outbox.isEmpty, isConnected else { pump?.invalidate(); pump = nil; return }
        sendNow(outbox.take(6).filter { $0.count <= 256 })
    }

    func sendNow(_ messages: [[UInt8]]) {
        guard isConnected, !messages.isEmpty else { return }
        sequence &+= 1
        transmit(Self.packet(messages, sequence: sequence, time: UInt32(truncatingIfNeeded: ticks), from: me), on: data)
    }

    /// For when the app quits: these, then goodbye. It takes about a tenth of a
    /// second, because the goodbye travels separately and can overtake them.
    func stop(after last: [[UInt8]]) {
        if isConnected {
            for i in stride(from: 0, to: last.count, by: 6) {
                sendNow(Array(last[i..<min(i + 6, last.count)]))
                usleep(5_000)
            }
            usleep(30_000)
        }
        stop()
    }

    /// Several messages in one packet, to be played at once.
    static func packet(_ messages: [[UInt8]], sequence: UInt16, time: UInt32, from: UInt32) -> [UInt8] {
        let list = Array(messages.joined(separator: [0]))       // no delay between them
        let length = list.count < 16 ? [UInt8(list.count)] : [0x80 | UInt8(list.count >> 8 & 0x0F), UInt8(list.count & 0xFF)]
        return [0x80, 0x61] + two(sequence) + four(time) + four(from) + length + list
    }

    private func tell(_ what: String, on fd: Int32) {
        transmit([0xFF, 0xFF] + Array(what.utf8) + Self.four(2) + Self.four(token) + Self.four(me) + (what == "IN" ? Array("MixingSurface".utf8) + [0] : []), on: fd)
    }
    private func transmit(_ b: [UInt8], on fd: Int32) {
        guard fd >= 0, let place else { return }
        Net.send(b, from: fd, to: Net.address(place.address, fd == data ? place.port + 1 : place.port))
    }

    static func two(_ n: UInt16) -> [UInt8] { [UInt8(n >> 8), UInt8(n & 0xFF)] }
    static func four(_ n: UInt32) -> [UInt8] { two(UInt16(n >> 16)) + two(UInt16(n & 0xFFFF)) }
    static func eight(_ n: UInt64) -> [UInt8] { four(UInt32(n >> 32)) + four(UInt32(n & 0xFFFF_FFFF)) }
    static func number(_ b: [UInt8], _ i: Int) -> UInt32 { b.count >= i + 4 ? b[i..<i + 4].reduce(0) { $0 << 8 | UInt32($1) } : 0 }

    // MARK: Sockets

    /// Two ports next to each other, as RTP likes them.
    private func openSockets() -> Bool {
        for _ in 0..<20 {
            guard let c = Self.open(port: 0), let p = Self.port(of: c) else { return false }
            if p < .max, let d = Self.open(port: p + 1) {
                control = c; data = d
                readers = [listen(c, onData: false), listen(d, onData: true)]
                return true
            }
            Net.close(c)
        }
        return false
    }
    private static func open(port: UInt16) -> Int32? {
        let fd = Net.socket(stream: false)
        guard fd >= 0 else { return nil }
        Net.dontBlock(fd)
        var a = Net.address(0, port)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if ok == 0 { return fd }
        Net.close(fd)
        return nil
    }
    private static func port(of fd: Int32) -> UInt16? {
        var a = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) } }
        return ok == 0 ? UInt16(bigEndian: a.sin_port) : nil
    }
    private func closeSockets() {
        for r in readers { r.cancel() }                         // closes them
        readers = []; control = -1; data = -1
    }
    private func listen(_ fd: Int32, onData: Bool) -> DispatchSourceRead {
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in self?.read(fd, onData: onData) }
        s.setCancelHandler { Net.close(fd) }
        s.resume()
        return s
    }
    private func read(_ fd: Int32, onData: Bool) {
        var b = [UInt8](repeating: 0, count: 2048)
        for _ in 0..<50 {                                       // no flood can hold up the faders
            guard fd == control || fd == data else { return }   // closed by what the last one said
            var from = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &b, b.count, 0, $0, &size) }
            }
            guard n > 0 else { return }
            guard UInt32(bigEndian: from.sin_addr.s_addr) == place?.address else { continue }       // only the Extender
            received(Array(b[..<n]), onData: onData)
        }
    }
}
