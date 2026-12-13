import Foundation
import Network

/// The SQ's own control protocol (TCP 51326), which SQ MixPad uses. Allen &
/// Heath doesn't document it. The message layout here follows the notes in
/// github.com/hrueger/allen-heath-sq-tools; AGENTS.md section 9 says what has
/// been checked on a real mixer.
///
/// `NativeRequest` is everything the app can say on this connection. Only the
/// controls at the end change anything on the mixer, and one is added only
/// after it has been tried on a real one.
/// On/off switches on an SQ input, all tried on a real SQ-5.
enum SQSwitch: String, CaseIterable {
    case eq, gate, comp

    var name: String {
        switch self {
        case .eq: return "EQ"
        case .gate: return "Gate"
        case .comp: return "Comp"
        }
    }
    /// Where its 0 or 1 is in a channel's block of the snapshot.
    var offset: Int {
        switch self {
        case .eq: return 173
        case .gate: return 121
        case .comp: return 302
        }
    }
    fileprivate var code: [UInt8] {
        switch self {
        case .eq: return [0x38, 0x11, 0x1A]
        case .gate: return [0x08, 0x0F, 0x0C]
        case .comp: return [0x08, 0x13, 0x0C]
        }
    }
}

enum NativeRequest: Equatable {
    case meterPort(UInt16)      // where to send meters; also opens the conversation
    case ack
    case stateAck
    case type
    case everything             // "tell me every parameter"
    case more(UInt8)            // 0D, 11, 0F: three follow-ups MixPad sends
    case stillHere
    case solo(place: UInt8, on: Bool)       // PAFL: what the engineer hears, not the mix
    case flip(SQSwitch, place: UInt8, on: Bool)

    static let followUps: [NativeRequest] = [.more(0x0D), .more(0x11), .more(0x0F)]

    var bytes: [UInt8] {
        switch self {
        case .meterPort(let p): return frame(0x00, [UInt8(p & 0xFF), UInt8(p >> 8)])
        case .ack: return frame(0x01)
        case .stateAck: return frame(0x14)
        case .type: return frame(0x0B, [0x02, 0x00])
        case .everything: return frame(0x0A, Array(repeating: 0xFF, count: 8192))
        case .more(let k): return frame(k)
        case .stillHere: return frame(0x03)
        case .solo(let place, let on): return [0xF7, 0x08, 0x15, 0x0C, place, 0x00, on ? 1 : 0, 0x00]
        case .flip(let s, let place, let on): return [0xF7] + s.code + [place, 0x00, on ? 1 : 0, 0x00]
        }
    }
    private func frame(_ kind: UInt8, _ body: [UInt8] = []) -> [UInt8] {
        let n = body.count
        return [0x7F, kind, UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), 0] + body
    }
}

/// `kind` is F7 for the 8-byte "one value changed" messages (body: 7 bytes).
struct NativeFrame: Equatable {
    let kind: UInt8
    let body: [UInt8]
}

/// Cuts the byte stream into frames: 7F, kind, 32-bit length, body; or F7 and
/// seven bytes. Stops for good at anything else, rather than guessing.
struct NativeFramer {
    private var waiting: [UInt8] = []
    private(set) var broken = false
    static let largest = 1 << 20

    mutating func feed(_ bytes: [UInt8], _ emit: (NativeFrame) -> Void) {
        guard !broken else { return }
        waiting += bytes
        var at = 0
        while at < waiting.count {
            let left = waiting.count - at
            if waiting[at] == 0xF7 {
                guard left >= 8 else { break }
                emit(NativeFrame(kind: 0xF7, body: Array(waiting[(at + 1)..<(at + 8)])))
                at += 8
            } else if waiting[at] == 0x7F {
                guard left >= 6 else { break }
                let n = (0..<4).reduce(0) { $0 | Int(waiting[at + 2 + $1]) << (8 * $1) }
                guard n <= Self.largest else { broken = true; break }
                guard left >= 6 + n else { break }
                emit(NativeFrame(kind: waiting[at + 1], body: Array(waiting[(at + 6)..<(at + 6 + n)])))
                at += 6 + n
            } else { broken = true; break }
        }
        waiting.removeFirst(at)
    }
}

/// What to say next while connecting.
struct NativeHandshake {
    private enum Step { case port, version, state, type, done }
    private var step = Step.port
    private(set) var version: [UInt8] = []
    var isDone: Bool { step == .done }

    mutating func heard(_ f: NativeFrame) -> NativeRequest? {
        switch (step, f.kind) {
        case (.port, 0x00): step = .version; return .ack
        case (.version, 0x02): step = .state; version = f.body; return .stateAck
        case (.state, 0x15): step = .type; return .type
        case (.type, 0x0C): step = .done; return .everything
        default: return nil
        }
    }
}

/// The block of every current value that the SQ sends after `.everything`.
/// The positions are known for one size only, so any other size is refused:
/// a different firmware may have moved everything.
struct SQSnapshot {
    static let size = 97376
    private let b: [UInt8]

    init?(_ body: [UInt8]) {
        guard body.count == Self.size else { return nil }
        b = body
    }

    /// Where a channel lives, for the ones the notes call confirmed.
    static func place(_ c: Channel) -> Int? {
        switch c {
        case .input(let n): return n - 1
        case .fxReturn(let n) where n <= 4: return 0x40 + n - 1
        case .aux(let n): return 0x58 + n - 1
        case .lr: return 0x68
        default: return nil
        }
    }
    static let places = 0..<126
    static func channel(at place: Int) -> Channel? { MixerModel.sq.channels.first { Self.place($0) == place } }

    /// A solo switched on or off somewhere else. The first byte isn't checked:
    /// 08 has been seen when another app did it, and nobody has looked at what
    /// the mixer's own PAFL key sends.
    static func solo(_ f: NativeFrame) -> (Channel, Bool)? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, b[1] == 0x15, b[2] == 0x0C, b[4] == 0, b[5] < 2, b[6] == 0, let c = channel(at: Int(b[3])) else { return nil }
        return (c, b[5] == 1)
    }

    /// An EQ, gate or compressor switched somewhere else.
    static func flipped(_ f: NativeFrame) -> (SQSwitch, Channel, Bool)? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, b[4] == 0, b[5] < 2, b[6] == 0,
              let s = SQSwitch.allCases.first(where: { $0.code.dropFirst().elementsEqual(b[1...2]) }), let c = channel(at: Int(b[3])) else { return nil }
        return (s, c, b[5] == 1)
    }
    /// For every input, by channel id.
    var switches: [String: [SQSwitch: Bool]] {
        var out: [String: [SQSwitch: Bool]] = [:]
        for c in MixerModel.sq.channels {
            guard case .input = c else { continue }
            for s in SQSwitch.allCases { out[c.id, default: [:]][s] = isOn(s, c) }
        }
        return out
    }

    /// nil if the byte isn't a plain 0 or 1.
    func isOn(_ s: SQSwitch, _ c: Channel) -> Bool? {
        guard let p = Self.place(c), Self.places.contains(p) else { return nil }
        let v = b[884 + p * 336 + s.offset]
        return v < 2 ? v == 1 : nil
    }
    /// For finding out where something is kept.
    func differences(from o: SQSnapshot) -> [Int] { b.indices.filter { b[$0] != o.b[$0] } }
    func byte(_ i: Int) -> UInt8 { b[i] }

    func name(_ place: Int) -> String {
        let field = b[(884 + place * 336)..<(884 + place * 336 + 16)].prefix { $0 != 0 }
        guard field.allSatisfy({ (0x20..<0x7F).contains($0) }) else { return "" }
        return String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
    /// Red, green and blue follow the name, then a byte that's 1 when a colour
    /// has been picked. As an index into `Layout.colours`; nil for none or
    /// black, which would leave the display unlit.
    func colour(_ place: Int) -> Int? {
        let at = 884 + place * 336 + 16
        guard b[at + 4] == 1 else { return nil }
        let c = (b[at] >= 128 ? 1 : 0) | (b[at + 1] >= 128 ? 2 : 0) | (b[at + 2] >= 128 ? 4 : 0)
        return c == 0 ? nil : c
    }
    func muted(_ place: Int) -> Bool { b[884 + place * 336 + 332] & 2 != 0 }
    func db(_ place: Int) -> Double {
        let at = 43520 + place * 300 + 96
        let db = (Double(Int(b[at]) | Int(b[at + 1]) << 8) - 0x8000) / 256
        return db < -100 ? Levels.minusInfinity : db            // a fader's lowest step is -89; below that is off
    }

    /// How many of the 12 mixes are auxes; the rest are groups. Seen on one
    /// setup only, so it counts only when the two add up.
    var auxes: Int? {
        let n = Int(b[65])
        return (0...12).contains(n) && (Int(b[61]) == 12 - n || Int(b[62]) == 12 - n) ? n : nil
    }

    /// By channel id, leaving out channels with neither.
    var labels: [String: Layout.Label] {
        var out: [String: Layout.Label] = [:]
        for c in MixerModel.sq.channels {
            guard let p = Self.place(c) else { continue }
            let l = Layout.Label(name: name(p), colour: colour(p))
            if !l.name.isEmpty || l.colour != nil { out[c.id] = l }
        }
        return out
    }
}

/// One packet of the SQ's meters: 7F, kind, 32-bit length, 16-bit values. Each
/// kind arrives about 25 times a second, and the app uses two of the six.
/// Every level here is before the fader.
///
/// - 16 (hex) is in threes: left, both sides, something unused here. Inputs
///   1-48 come first, then the 12 mixes as left and right, groups before
///   auxes, then LR.
/// - 07 has the FX units from value 468, 18 values each: 0-2 go in, 3 and 4
///   come out left and right.
struct SQMeters {
    private let b: [UInt8], kind: UInt8
    private static let values: [UInt8: Int] = [0x16: 584, 0x07: 708]

    init?(_ packet: [UInt8]) {
        guard packet.count > 6, packet[0] == 0x7F, let n = Self.values[packet[1]], packet.count == 6 + n * 2,
              Int(packet[2]) | Int(packet[3]) << 8 == n * 2, packet[4] == 0, packet[5] == 0 else { return nil }
        b = packet; kind = packet[1]
    }

    /// Nil when this packet doesn't carry that channel. `auxes` is how many the
    /// mixer is set up to have; without it there's no telling where they start.
    func db(_ c: Channel, auxes: Int?) -> Double? {
        func louder(_ i: Int) -> Double { max(value(i), value(i + 1)) }
        switch (kind, c) {
        case (0x16, .input(let n)) where (1...48).contains(n): return louder((n - 1) * 3)
        case (0x16, .aux(let n)):
            guard let auxes, (1...12).contains(auxes), (1...auxes).contains(n) else { return nil }
            return louder((48 + 2 * (12 - auxes + n - 1)) * 3)
        case (0x16, .lr): return louder(72 * 3)
        case (0x07, .fxReturn(let n)) where (1...4).contains(n): return louder(468 + (n - 1) * 18 + 3)
        default: return nil
        }
    }
    private func value(_ i: Int) -> Double { (Double(Int(b[6 + i * 2]) | Int(b[7 + i * 2]) << 8) - 0x8000) / 256 }
}

/// Connects, reads one snapshot and leaves, so it doesn't hold one of the
/// mixer's app connections for nothing. With `keeps` it stays for the meters
/// and a fresh snapshot every second, and `done` only reports why it ended.
/// Callbacks arrive on the main thread.
final class NativeReader {
    static let port: UInt16 = 51326
    static let patience: TimeInterval = 10

    /// For the probe: every frame and meter packet, and how long to stay.
    var onFrame: (NativeFrame) -> Void = { _ in }
    var onMeter: ([UInt8]) -> Void = { _ in }
    var stay: TimeInterval = 0
    var keeps = false
    var onSnapshot: (SQSnapshot) -> Void = { _ in }
    static let silence: TimeInterval = 6

    private(set) var handshake = NativeHandshake()
    private let done: (Result<SQSnapshot, AppError>) -> Void
    private let host: String, portNumber: UInt16
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "native-reader")
    private var framer = NativeFramer()
    private var udp: Int32 = -1
    private var udpSource: DispatchSourceRead?
    private var result: Result<SQSnapshot, AppError>?
    private var timers: [Timer] = []
    private var finished = false
    private var lastHeard = ProcessInfo.processInfo.systemUptime

    init(host: String, port: UInt16 = NativeReader.port, done: @escaping (Result<SQSnapshot, AppError>) -> Void) {
        self.host = host; portNumber = port; self.done = done
    }

    func start() {
        guard IPv4Address(host) != nil, let p = NWEndpoint.Port(rawValue: portNumber) else { return finish(.failure(AppError(.badAddress, host))) }
        let meters = openUDP()
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 4
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: NWParameters(tls: nil, tcp: tcp))
        connection = c
        c.stateUpdateHandler = { [weak self] s in
            DispatchQueue.main.async {
                guard let self, !self.finished else { return }
                switch s {
                case .ready: self.send(.meterPort(meters)); self.receive(c)
                case .waiting(let e), .failed(let e): self.fail(e.localizedDescription)
                default: break
                }
            }
        }
        c.start(queue: queue)
        after(Self.patience) { if $0.result == nil { $0.fail("no full answer within \(Int(Self.patience)) seconds (reached step \($0.handshake))") } }
    }

    func cancel() { finished = true; close() }

    /// False if it can't be sent: no such channel here, or the mixer hasn't
    /// sent a snapshot this app understands.
    @discardableResult
    func solo(_ c: Channel, _ on: Bool) -> Bool { change(c) { .solo(place: $0, on: on) } }
    @discardableResult
    func flip(_ s: SQSwitch, _ c: Channel, _ on: Bool) -> Bool { change(c) { .flip(s, place: $0, on: on) } }

    private func change(_ c: Channel, _ request: (UInt8) -> NativeRequest) -> Bool {
        guard !finished, case .success? = result, let p = SQSnapshot.place(c).flatMap(UInt8.init(exactly:)) else { return false }
        send(request(p))
        return true
    }

    private func after(_ s: TimeInterval, _ f: @escaping (NativeReader) -> Void) {
        let t = Timer(timeInterval: s, repeats: false) { [weak self] _ in if let self, !self.finished { f(self) } }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    private func send(_ r: NativeRequest) {
        connection?.send(content: Data(r.bytes), completion: .contentProcessed { _ in })
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, ended, error in
            DispatchQueue.main.async {
                guard let self, !self.finished else { return }
                if let data { self.framer.feed([UInt8](data)) { self.heard($0) } }
                guard !self.finished else { return }
                if self.framer.broken { self.fail("the mixer sent something this app doesn't know") }
                else if ended || error != nil { self.fail(error?.localizedDescription ?? "the mixer closed the connection") }
                else { self.receive(c) }
            }
        }
    }

    private func heard(_ f: NativeFrame) {
        lastHeard = ProcessInfo.processInfo.systemUptime
        onFrame(f)
        if let r = handshake.heard(f) {
            send(r)
            if r == .everything {
                for (i, m) in NativeRequest.followUps.enumerated() { after(0.04 * Double(i + 1)) { $0.send(m) } }
                keepAlive()
            }
        }
        guard handshake.isDone, f.kind == 0x04, f.body.count > 50_000, result == nil || keeps else { return }
        let r: Result<SQSnapshot, AppError> = SQSnapshot(f.body).map { .success($0) }
            ?? .failure(AppError(.namesUnknownFormat, "\(f.body.count) bytes, version \(handshake.version)"))
        result = r
        if keeps, case .success(let s) = r { onSnapshot(s); return }
        if stay > 0 { after(stay) { $0.finish(r) } } else { finish(r) }
    }

    private func keepAlive() {
        after(1) {
            if $0.keeps, ProcessInfo.processInfo.systemUptime - $0.lastHeard > Self.silence { return $0.fail("nothing heard for \(Int(Self.silence)) seconds") }
            $0.timers.removeAll { !$0.isValid }
            $0.send(.stillHere); $0.keepAlive()
        }
    }

    private func fail(_ why: String) { finish((keeps ? nil : result) ?? .failure(AppError(.namesNotRead, "\(host):\(portNumber): \(why)"))) }

    private func finish(_ r: Result<SQSnapshot, AppError>) {
        guard !finished else { return }
        finished = true
        close()
        done(r)
    }

    private func close() {
        timers.forEach { $0.invalidate() }; timers = []
        connection?.stateUpdateHandler = nil
        connection?.cancel(); connection = nil
        udpSource?.cancel(); udpSource = nil        // its cancel handler closes the socket
        if udp >= 0 { Darwin.close(udp); udp = -1 }
    }
    deinit { close() }

    /// The conversation starts with a port for meters, so there has to be one.
    /// When only names are wanted nothing reads it, and it's closed after a moment.
    private func openUDP() -> UInt16 {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        guard s >= 0 else { return 0 }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, size) == 0 && getsockname(s, $0, &size) == 0 }
        }
        guard ok else { Darwin.close(s); return 0 }
        guard stay > 0 || keeps else { udp = s; return UInt16(bigEndian: a.sin_port) }
        let source = DispatchSource.makeReadSource(fileDescriptor: s, queue: .main)
        source.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 2048)
            let n = recv(s, &buf, buf.count, MSG_DONTWAIT)
            if n > 0 { self?.onMeter(Array(buf.prefix(n))) }
        }
        source.setCancelHandler { Darwin.close(s) }
        source.resume()
        udpSource = source
        return UInt16(bigEndian: a.sin_port)
    }
}
