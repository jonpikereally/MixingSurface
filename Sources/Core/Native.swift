import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The mixers' own control protocol (TCP 51326), which the MixPad apps use.
/// Allen & Heath doesn't document it. The message layout here follows the
/// notes in github.com/hrueger/allen-heath-sq-tools, the CQ's was learned from
/// CQ MixPad; PROTOCOL.md says what has been checked on a real mixer.
///
/// `NativeRequest` is everything the app can say on this connection. Only the
/// controls at the end change anything on the mixer, and one is added only
/// after it has been tried on a real one.
enum NativeRequest: Equatable {
    case meterPort(UInt16)      // where to send meters; also opens the conversation
    case ack
    case stateAck
    case type
    case everything             // "tell me every parameter"
    case more(UInt8)            // 0D, 11, 0F: three follow-ups MixPad sends
    case stillHere
    case changes                // CQ: "tell me every change"
    case join                   // CQ: "let me in"
    case alive                  // CQ, by UDP: without it the meters would stop
    case solo(place: UInt8, on: Bool)       // SQ PAFL: what the engineer hears, not the mix
    case toggleSolo(place: UInt8)           // CQ Listen: same 8 bytes on and off
    case set(MixerControl.Spot, place: UInt8, Int)
    case select(strip: UInt8, place: UInt8) // SQ: what it says itself when a Sel key is pressed. Only the strip counts (`SQLayerGuess`)
    case layer(UInt8)                       // SQ: what it says itself when a layer key is pressed. Sent only to an SQ-Rack

    static let followUps: [NativeRequest] = [.more(0x0D), .more(0x11), .more(0x0F)]

    var bytes: [UInt8] {
        switch self {
        case .meterPort(let p): return frame(0x00, [UInt8(p & 0xFF), UInt8(p >> 8)])
        case .ack: return frame(0x01)
        case .stateAck: return frame(0x14)
        case .type: return frame(0x0B, [0x02, 0x00])
        case .everything: return frame(0x0A, Array(repeating: 0xFF, count: 8192))
        case .more(let k): return frame(k)
        case .stillHere: return frame(0x03)              // answered with every current value
        case .changes: return frame(0x0B, Array(repeating: 0xFF, count: 8192))
        case .join: return frame(0x0C, [0x02, 0x00])
        case .alive: return frame(0x05)
        case .solo(let place, let on): return [0xF7, 0x08, 0x15, 0x0C, place, 0x00, on ? 1 : 0, 0x00]
        case .toggleSolo(let place): return [0xF7, 0x17, 0x17, 0x0C, place, 0x00, 0x00, 0x00]
        case .select(let strip, let place): return [0xF7, 0x08, 0x09, 0x0C, strip, 0x00, 0x01, place]
        case .layer(let l): return [0xF7, 0x08, 0x09, 0x0E, l, 0x00, 0x00, 0x00]
        case .set(let s, let place, let v): return [0xF7] + s.code + [place, s.index, UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
        }
    }
    private func frame(_ kind: UInt8, _ body: [UInt8] = []) -> [UInt8] {
        let n = body.count
        return [0x7F, kind, UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), 0] + body
    }
}

/// `kind` is F7 for the 8-byte "one value changed" messages (body: 7 bytes, or
/// 8 for two sorts the CQ has).
struct NativeFrame: Equatable {
    let kind: UInt8
    let body: [UInt8]
}

/// Cuts the byte stream into frames: 7F, kind, 32-bit length, body; or F7 and
/// seven bytes. Stops for good at anything else, rather than guessing.
struct NativeFramer {
    let model: MixerModel
    init(_ m: MixerModel) { model = m }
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
                // From DigiMixer's notes on the CQ; not seen here yet.
                let n = model == .cq && [[0x12, 0x23], [0x13, 0x16]].contains([waiting[at + 1], waiting[at + 3]]) ? 9 : 8
                guard left >= n else { break }
                emit(NativeFrame(kind: 0xF7, body: Array(waiting[(at + 1)..<(at + n)])))
                at += n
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
    private enum Step { case port, version, state, type, join, refused, done }
    private var step = Step.port
    private(set) var version: [UInt8] = []
    let model: MixerModel
    init(_ m: MixerModel) { model = m }
    var isDone: Bool { step == .done }
    /// The CQ has said that another app is in the way.
    var isRefused: Bool { step == .refused }

    mutating func heard(_ f: NativeFrame) -> [NativeRequest] {
        switch (model, step, f.kind) {
        case (_, .port, 0x00): step = .version; return [.ack]
        case (_, .version, 0x02):
            version = f.body
            step = model == .sq ? .state : .join
            return model == .sq ? [.stateAck] : [.changes, .join]
        case (.sq, .state, 0x15): step = .type; return [.type]
        case (.sq, .type, 0x0C): step = .done; return [.everything]
        case (.cq, .join, 0x0D):
            step = f.body.first == 1 ? .done : .refused
            return isDone ? [.stillHere] : []
        default: return []
        }
    }
}

/// Where things are in a snapshot: a block for every place, and another for
/// what it sends. Known for one size only, so any other size is refused: a
/// different firmware may have moved everything.
struct NativeMap {
    let size: Int
    let blocks: Int, blockSize: Int, mute: Int
    let sends: Int, sendSize: Int, mainLevel: Int
    let places: Range<Int>
}

extension MixerModel {
    var map: NativeMap {
        switch self {
        case .sq: return NativeMap(size: 97376, blocks: 884, blockSize: 336, mute: 332, sends: 43520, sendSize: 300, mainLevel: 96, places: 0..<126)
        case .cq: return NativeMap(size: 42824, blocks: 0x180, blockSize: 280, mute: 279, sends: 0x4D9C, sendSize: 168, mainLevel: 48, places: 0..<0x44)
        case .dmix: return NativeMap(size: 0, blocks: 0, blockSize: 0, mute: 0, sends: 0, sendSize: 0, mainLevel: 0, places: 0..<0)
        }
    }
    /// Where a channel lives, for the ones that are known.
    func place(_ c: Channel) -> Int? {
        guard self != .dmix else { return nil }
        switch (self, c) {
        case (_, .input(let n)): return n - 1
        case (.sq, .fxReturn(let n)) where n <= 4: return 0x40 + n - 1
        case (.sq, .aux(let n)): return 0x58 + n - 1
        case (.sq, .lr): return 0x68
        case (.cq, .stereo(let n)): return 0x18 + (n - 1) * 2
        case (.cq, .usb): return 0x1C
        case (.cq, .bluetooth): return 0x1E
        case (.cq, .fxReturn(let n)): return 0x20 + n - 1
        case (.cq, .aux(let n)): return 0x30 + n - 1
        case (.cq, .lr): return 0x38
        default: return nil
        }
    }
    func channel(at place: Int) -> Channel? { channels.first { self.place($0) == place } }

    /// What a strip of the SQ's own layers holds, by the same numbers. Groups, FX
    /// sends and matrices are only read here: the numbers come from where its
    /// standard layers have them, and nothing is sent to these places.
    func channel(onLayer place: Int) -> Channel? {
        switch place {
        case 0x48...0x53: return .group(place - 0x48 + 1)
        case 0x6B...0x6E: return .fxSend(place - 0x6B + 1)
        case 0x73...0x75: return .matrix(place - 0x73 + 1)
        default: return channel(at: place)
        }
    }
}

/// Every current value, as the mixer sends it in one block.
struct MixerSnapshot {
    let model: MixerModel
    private let b: [UInt8], map: NativeMap

    init?(_ body: [UInt8], from m: MixerModel) {
        model = m; map = m.map
        guard body.count == map.size else { return nil }
        b = body
    }
    private func start(_ place: Int) -> Int { map.blocks + place * map.blockSize }

    /// SQ only: a solo switched on or off somewhere else. The first byte isn't checked:
    /// 08 has been seen when another app did it, and nobody has looked at what
    /// the mixer's own PAFL key sends.
    static func solo(_ f: NativeFrame) -> (Channel, Bool)? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, b[1] == 0x15, b[2] == 0x0C, b[4] == 0, b[5] < 2, b[6] == 0, let c = MixerModel.sq.channel(at: Int(b[3])) else { return nil }
        return (c, b[5] == 1)
    }

    /// SQ only: the channel that's now selected, whoever did it. The inner nil
    /// is something without channel processing, such as an FX send.
    static func selected(_ f: NativeFrame) -> Channel?? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, b[0...3] == [0x34, 0x34, 0x0C, 0x01], b[5] == 1, b[6] == 0 else { return nil }
        return .some(MixerModel.sq.channel(at: Int(b[4])))
    }

    /// SQ only: one of its Sel keys was pressed: the strip (0 is the first) of the
    /// layer it's showing, and the channel there. Sent before `selected`.
    static func selKey(_ f: NativeFrame) -> (strip: Int, channel: Channel?)? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, b[0...2] == [0x08, 0x09, 0x0C], b[3] < 32, b[4] == 0, b[5] == 1 else { return nil }
        return (Int(b[3]), MixerModel.sq.channel(onLayer: Int(b[6])))
    }

    /// SQ only: a layer key was pressed on it. 0 is layer A. The snapshot doesn't say which one is in use.
    static func layerKey(_ f: NativeFrame) -> Int? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, b[0...2] == [0x08, 0x09, 0x0E], b[3] < 6, b[4...6] == [0, 0, 0] else { return nil }
        return Int(b[3])
    }
    /// SQ: its layers A to F as channel ids, "" for an empty strip. Each has FF and
    /// then 32 strips (an SQ-7 has 32 faders) of kind, number and 0: kind 1 is a
    /// channel and 2 a DCA. Anything else, such as a MIDI strip, counts as empty.
    /// None at all when there's nothing in them that makes sense.
    var layers: [[String]] {
        guard model == .sq else { return [] }
        let all = (0..<6).map { l in
            (0..<32).map { s -> String in
                let at = 104 + l * 97 + 1 + s * 3, n = Int(b[at + 1])
                let c: Channel? = b[at + 2] != 0 ? nil : b[at] == 1 ? model.channel(onLayer: n) : b[at] == 2 && n < 8 ? .dca(n + 1) : nil
                return c?.id ?? ""
            }
        }
        return all.contains { $0.contains { !$0.isEmpty } } ? all : []
    }

    /// CQ only: live solo (Listen) bitmask, sent by UDP as kind 0A (92 bytes).
    /// Bit `place % 8` of body byte `4 + place / 8` is 1 while that channel is soloed.
    static func cqSolos(_ packet: [UInt8]) -> Set<String>? {
        guard packet.count == 6 + 92, packet[0] == 0x7F, packet[1] == 0x0A,
              packet[2] == 92, packet[3] == 0, packet[4] == 0, packet[5] == 0 else { return nil }
        if packet[10..<18].allSatisfy({ $0 == 0 }) { return [] }
        var out: Set<String> = []
        for c in MixerModel.cq.channels {
            guard let p = MixerModel.cq.place(c), (0..<64).contains(p) else { continue }
            if packet[10 + p / 8] & (1 << (p % 8)) != 0 { out.insert(c.id) }
        }
        return out
    }

    /// One of a channel's settings changed somewhere else.
    static func changed(_ f: NativeFrame, on m: MixerModel) -> (MixerControl, Channel, Int)? {
        let b = f.body
        guard f.kind == 0xF7, b.count == 7, let c = m.channel(at: Int(b[3])),
              let s = MixerControl.list(for: c, on: m).first(where: { s in s.spot(for: c, on: m).map { $0.index == b[4] && $0.code.dropFirst().elementsEqual(b[1...2]) } ?? false }) else { return nil }
        let v = Int(b[5]) | Int(b[6]) << 8
        return s.size == 1 && !s.allows(v) ? nil : (s, c, v)
    }
    /// Every setting of the channels that can be opened, by channel id.
    var settings: [String: [MixerControl: Int]] {
        var out: [String: [MixerControl: Int]] = [:]
        for c in model.channels {
            if case .aux(let n) = c, n > auxes ?? 0 { continue }        // the rest are groups
            for s in MixerControl.list(for: c, on: model) { out[c.id, default: [:]][s] = value(s, c) }
        }
        return out
    }

    /// nil if a switch's byte isn't a plain 0 or 1, or a list has no such step.
    func value(_ s: MixerControl, _ c: Channel) -> Int? {
        guard let at = position(s, c) else { return nil }
        if s.size == 1 { return s.allows(Int(b[at])) ? Int(b[at]) : nil }
        return Int(b[at]) | Int(b[at + 1]) << 8
    }
    func position(_ s: MixerControl, _ c: Channel) -> Int? {
        guard let p = model.place(c), map.places.contains(p), let spot = s.spot(for: c, on: model) else { return nil }
        return start(p) + spot.offset
    }
    /// For finding out where something is kept.
    func differences(from o: MixerSnapshot) -> [Int] { b.indices.filter { b[$0] != o.b[$0] } }
    func byte(_ i: Int) -> UInt8 { b[i] }

    func name(_ place: Int) -> String {
        let field = b[start(place)..<(start(place) + 16)].prefix { $0 != 0 }
        guard field.allSatisfy({ (0x20..<0x7F).contains($0) }) else { return "" }
        return String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
    /// Red, green and blue follow the name, then a byte that's 1 when a colour
    /// has been picked. As an index into `Layout.colours`; nil for none or
    /// black, which would leave the display unlit. A CQ has the colour's number
    /// in its list there.
    func colour(_ place: Int) -> Int? {
        let at = start(place) + 16
        guard b[at + 4] == 1 else { return nil }
        if model == .cq { return Self.cqColours[b[at]] }
        let c = (b[at] >= 128 ? 1 : 0) | (b[at + 1] >= 128 ? 2 : 0) | (b[at + 2] >= 128 ? 4 : 0)
        return c == 0 ? nil : c
    }
    /// CQ colour index (+16, when +20 == 1) to `Layout.colours`:
    /// 1 red, 2 orange (-> yellow), 3 yellow, 4 green, 5 blue, 6 purple (-> magenta).
    /// 0 is grey/none (+20 == 0).
    private static let cqColours: [UInt8: Int] = [1: 1, 2: 3, 3: 3, 4: 2, 5: 4, 6: 5]
    func muted(_ place: Int) -> Bool { b[start(place) + map.mute] & 2 != 0 }
    func db(_ place: Int) -> Double {
        let at = map.sends + place * map.sendSize + map.mainLevel
        let db = (Double(Int(b[at]) | Int(b[at + 1]) << 8) - 0x8000) / 256
        return db < -100 ? Levels.minusInfinity : db            // a fader's lowest step is -89; below that is off
    }

    /// SQ: how many of the 12 mixes are auxes; the rest are groups. Seen on one
    /// setup only, so it counts only when the two add up. A CQ always has 6 outputs.
    var auxes: Int? {
        guard model == .sq else { return 6 }
        let n = Int(b[65])
        return (0...12).contains(n) && (Int(b[61]) == 12 - n || Int(b[62]) == 12 - n) ? n : nil
    }

    /// SQ: the inputs that are the right half of a stereo pair, from one bit for
    /// each of the 24 pairs. MIDI never answers for them: the left one has the
    /// level, mute and balance of both. On the SQ-5 checked, all 24 agreed.
    var rightHalves: Set<Int> {
        model == .sq ? Set((0..<24).filter { b[72 + $0 / 8] & 1 << ($0 % 8) != 0 }.map { $0 * 2 + 2 }) : []
    }

    /// By channel id, leaving out channels with neither.
    var labels: [String: Layout.Label] {
        var out: [String: Layout.Label] = [:]
        for c in model.channels {
            guard let p = model.place(c) else { continue }
            let l = Layout.Label(name: name(p), colour: colour(p))
            if !l.name.isEmpty || l.colour != nil { out[c.id] = l }
        }
        return out
    }
}

/// One packet of the mixer's meters: 7F, kind, 32-bit length, 16-bit values.
/// Each kind arrives about 25 times a second, and the app uses two of the SQ's
/// six and two of the CQ's five. An input's level here is before its fader.
///
/// - SQ 16 (hex) is in threes: left, both sides, something unused here. Inputs
///   1-48 come first, then the 12 mixes as left and right, groups before
///   auxes, then LR.
/// - SQ 07 has the FX units from value 468, 18 values each: 0-2 go in, 3 and 4
///   come out left and right.
/// - CQ 17 is in threes, level first: inputs 1-16, left and right of ST, USB and
///   Bluetooth, ten unused, outputs 1-6, then LR left and right.
/// - CQ 09 has the 4 FX units from value 296, 8 values each: 0-1 go in, 2-3 come
///   out left and right.
struct MixerMeters {
    private let b: [UInt8], kind: UInt8, model: MixerModel
    private let dmixVU: [String: Data]?
    private static let values: [MixerModel: [UInt8: Int]] = [.sq: [0x16: 584, 0x07: 708], .cq: [0x17: 380, 0x09: 404]]

    init?(_ packet: [UInt8], from m: MixerModel) {
        guard packet.count > 6, packet[0] == 0x7F, let n = Self.values[m]?[packet[1]], packet.count == 6 + n * 2,
              Int(packet[2]) | Int(packet[3]) << 8 == n * 2, packet[4] == 0, packet[5] == 0 else { return nil }
        b = packet; kind = packet[1]; model = m; dmixVU = nil
    }

    init?(dmixVU: [String: Data]) {
        guard !dmixVU.isEmpty else { return nil }
        b = []; kind = 0; model = .dmix; self.dmixVU = dmixVU
    }

    /// Converts a dMix 128 VU byte (0...255) to the MCU meter dB scale (0 dB = -18 dBFS).
    static func dmixDB(_ byte: UInt8) -> Double {
        byte == 0 ? Levels.minusInfinity : (Double(byte) * 0.004167508166392142 - 1.0) * 80.0 + 18.0
    }

    /// Normalized 0.0...1.0 meter reading for Personal Mix (dMix 128 only).
    func dmixMeter(for c: Channel) -> Double? {
        guard model == .dmix, let d = db(c, auxes: nil) else { return nil }
        if d <= -100 { return 0 }
        return min(max((d + 62.0) / 80.0, 0.0), 1.0)
    }

    /// Nil when this packet doesn't carry that channel. `auxes` is how many the
    /// mixer is set up to have; without it there's no telling where they start.
    func db(_ c: Channel, auxes: Int?) -> Double? {
        if model == .dmix, let vu = dmixVU {
            func mono(_ key: String, _ index: Int) -> Double? {
                guard let d = vu[key], index >= 0, index < d.count else { return nil }
                return Self.dmixDB(d[d.startIndex + index])
            }
            func stereo(_ key: String, _ index: Int) -> Double? {
                guard let d = vu[key], index >= 0, index * 2 + 1 < d.count else { return nil }
                let l = d[d.startIndex + index * 2], r = d[d.startIndex + index * 2 + 1]
                return Self.dmixDB(max(l, r))
            }
            switch c {
            case .input(let n) where (1...128).contains(n): return mono("in.pre", n - 1)
            case .aux(let n) where (1...32).contains(n): return mono("aux.pre", n - 1)
            case .group(let n) where (1...12).contains(n): return stereo("sub.pre", n - 1)
            case .fxSend(let n) where (1...12).contains(n): return stereo("fx.pre", n - 1)
            case .fxReturn(let n) where (1...12).contains(n): return stereo("fxr.pre", n - 1)
            case .matrix(let n) where (1...16).contains(n): return mono("mtx.pre", n - 1)
            case .lr: return stereo("m.pre", 0)
            default: return nil
            }
        }
        func louder(_ i: Int) -> Double { max(value(i), value(i + 1)) }
        if model == .cq {
            func pair(_ n: Int) -> Double { max(value(n * 3), value(n * 3 + 3)) }
            switch (kind, c) {
            case (0x17, .input(let n)) where (1...16).contains(n): return value((n - 1) * 3)
            case (0x17, .stereo(1)): return pair(16)
            case (0x17, .usb): return pair(18)
            case (0x17, .bluetooth): return pair(20)
            case (0x17, .aux(let n)) where (1...6).contains(n): return value((32 + n - 1) * 3)
            case (0x17, .lr): return pair(38)
            case (0x09, .fxReturn(let n)) where (1...4).contains(n): return louder(296 + (n - 1) * 8 + 2)
            default: return nil
            }
        }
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
/// SQ: its Sel message names a strip, and it selects whatever is on that strip
/// of the layer it's showing, whichever channel the message names. Seen on an
/// SQ-Rack showing layer B (2026-12-14): Ip 3 asked for on strip 3 selected
/// Ip 19, and on strip 10 Ip 26. So a channel can only be selected while the SQ
/// shows a layer it's on, and this keeps track of which layer that may be, from
/// its layer and Sel keys and from the answers to our own selects.
struct SQLayerGuess: Equatable {
    /// The layers (0 is A) it may be showing: all six until something says.
    private(set) var choices: Set<Int> = Set(0..<6)
    var known: Int? { choices.count == 1 ? choices.first : nil }
    var isUnknown: Bool { choices.count == 6 }

    mutating func layerKey(_ l: Int) { if (0..<6).contains(l) { choices = [l] } }

    /// It selected `id` from strip `s` of the layer it's showing. When that
    /// doesn't fit what was thought, it moved without saying.
    mutating func heard(_ id: String, strip s: Int, in layers: [[String]]) {
        let fits = Set(layers.indices.filter { $0 < 6 && layers[$0].indices.contains(s) && layers[$0][s] == id })
        guard !fits.isEmpty else { return }
        let both = fits.intersection(choices)
        choices = both.isEmpty ? fits : both
    }

    /// Where `id` is: on a layer the SQ may be showing if it can, else the first
    /// layer that has it. Nil when it's on none.
    func place(of id: String, in layers: [[String]]) -> (layer: Int, strip: Int)? {
        let order = choices.sorted() + (0..<6).filter { !choices.contains($0) }
        for l in order where layers.indices.contains(l) {
            if let s = layers[l].firstIndex(of: id) { return (l, s) }
        }
        return nil
    }

    /// The strip to name to select `id`: where it is on the first layer the SQ
    /// may be showing. Nil when it's on none of them.
    func strip(of id: String, in layers: [[String]]) -> Int? {
        for l in choices.sorted() where layers.indices.contains(l) {
            if let s = layers[l].firstIndex(of: id) { return s }
        }
        return nil
    }
}

final class NativeReader {
    static let port: UInt16 = 51326, ownPort: UInt16 = 21326        // as in MixerLink
    static let patience: TimeInterval = 10

    /// For the probe: every frame and meter packet, and how long to stay.
    var onFrame: (NativeFrame) -> Void = { _ in }
    var onMeter: ([UInt8]) -> Void = { _ in }
    var stay: TimeInterval = 0
    var keeps = false
    var from: UInt16 = 0
    var onSnapshot: (MixerSnapshot) -> Void = { _ in }
    static let silence: TimeInterval = 6

    private(set) var handshake: NativeHandshake
    private let done: (Result<MixerSnapshot, AppError>) -> Void
    private let host: String, portNumber: UInt16, model: MixerModel
    private var connection: TCPStream?
    private var framer: NativeFramer
    private var udp: Int32 = -1
    private var mixerUDP: UInt16?               // where a CQ listens for `.alive`
    private var beats = 0
    private var udpSource: DispatchSourceRead?
    private var result: Result<MixerSnapshot, AppError>?
    private var timers: [Timer] = []
    private var finished = false
    private var lastHeard = ProcessInfo.processInfo.systemUptime

    init(_ model: MixerModel, host: String, port: UInt16 = NativeReader.port, done: @escaping (Result<MixerSnapshot, AppError>) -> Void) {
        self.model = model; self.host = host; portNumber = port; self.done = done
        handshake = NativeHandshake(model); framer = NativeFramer(model)
    }

    func start() {
        guard Net.number(host) != nil else { return finish(.failure(AppError(.badAddress, host))) }
        let meters = openUDP()
        let c = TCPStream(host: host, port: portNumber, keepAlive: false, from: from)
        connection = c
        c.onReady = { [weak self] in self?.send(.meterPort(meters)) }
        c.onBytes = { [weak self] in
            guard let self, !self.finished else { return }
            self.framer.feed($0) { self.heard($0) }
            if !self.finished, self.framer.broken { self.fail("the mixer sent something this app doesn't know") }
        }
        c.onEnd = { [weak self] in if let self, !self.finished { self.ended($0.why) } }
        c.start()
        after(Self.patience) { if $0.result == nil { $0.fail("no full answer within \(Int(Self.patience)) seconds (reached step \($0.handshake))") } }
    }

    func cancel() { finished = true; close() }

    /// False if it can't be sent: no such channel here, or the mixer hasn't
    /// sent a snapshot this app understands.
    @discardableResult
    func solo(_ c: Channel, _ on: Bool) -> Bool {
        change(c) { model == .sq ? .solo(place: $0, on: on) : .toggleSolo(place: $0) }
    }
    @discardableResult
    func set(_ s: MixerControl, _ c: Channel, _ v: Int) -> Bool {
        guard MixerControl.list(for: c, on: model).contains(s), !s.locked(on: c), s.allows(v), let spot = s.spot(for: c, on: model) else { return false }
        return change(c) { .set(spot, place: $0, v) }
    }

    /// As if the Sel key of `strip` (0 is the first) was pressed on the mixer,
    /// which answers with what's now selected. That's whatever is on the strip
    /// in the layer it's showing, whichever channel this names (`SQLayerGuess`).
    @discardableResult
    func select(_ c: Channel, strip: Int) -> Bool {
        guard model.selects, let s = UInt8(exactly: strip), s < 32 else { return false }
        return change(c) { .select(strip: s, place: $0) }
    }

    /// As if one of its layer keys (0 is A) was pressed. An SQ-Rack took it
    /// without answering (PROTOCOL.md); only sent to one, which has no faders to move.
    @discardableResult
    func showLayer(_ l: Int) -> Bool {
        guard model == .sq, (0..<6).contains(l), !finished, case .success? = result else { return false }
        send(.layer(UInt8(l)))
        return true
    }

    private func change(_ c: Channel, _ request: (UInt8) -> NativeRequest) -> Bool {
        guard !finished, case .success? = result, let p = model.place(c).flatMap(UInt8.init(exactly:)) else { return false }
        send(request(p))
        return true
    }

    private func after(_ s: TimeInterval, _ f: @escaping (NativeReader) -> Void) {
        // Not Timer(timeInterval:), which goes off at once on Linux.
        let t = Timer(fire: Date(timeIntervalSinceNow: s), interval: 0, repeats: false) { [weak self] _ in if let self, !self.finished { f(self) } }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    private func send(_ r: NativeRequest) {
        connection?.send(r.bytes)
    }

    private func heard(_ f: NativeFrame) {
        lastHeard = ProcessInfo.processInfo.systemUptime
        onFrame(f)
        if model == .cq, f.kind == 0x00, f.body.count >= 2 { mixerUDP = UInt16(f.body[0]) | UInt16(f.body[1]) << 8 }
        let replies = handshake.heard(f)
        replies.forEach(send)
        if handshake.isRefused { return finish(.failure(AppError(.mixerTaken, "\(host):\(portNumber): the mixer refused the connection"))) }
        if handshake.isDone, !replies.isEmpty {
            if model == .sq { for (i, m) in NativeRequest.followUps.enumerated() { after(0.04 * Double(i + 1)) { $0.send(m) } } }
            keepAlive()
        }
        guard handshake.isDone, f.kind == 0x04, f.body.count > model.map.size / 2, result == nil || keeps else { return }
        let r: Result<MixerSnapshot, AppError> = MixerSnapshot(f.body, from: model).map { .success($0) }
            ?? .failure(AppError(.namesUnknownFormat, "\(f.body.count) bytes, version \(handshake.version)"))
        result = r
        if keeps, case .success(let s) = r { onSnapshot(s); return }
        if stay > 0 { after(stay) { $0.finish(r) } } else { finish(r) }
    }

    private func keepAlive() {
        after(1) {
            if $0.keeps, ProcessInfo.processInfo.systemUptime - $0.lastHeard > Self.silence { return $0.fail("nothing heard for \(Int(Self.silence)) seconds") }
            $0.timers.removeAll { !$0.isValid }
            $0.beats += 1
            if $0.model == .cq { $0.sayAlive() }
            if $0.model == .sq || $0.beats % 2 == 0 { $0.send(.stillHere) }     // CQ MixPad asks once only, so go easy
            $0.keepAlive()
        }
    }

    private func sayAlive() {
        guard udp >= 0, let mixerUDP, let a = Net.number(host) else { return }
        Net.send(NativeRequest.alive.bytes, from: udp, to: Net.address(a, mixerUDP))
    }

    /// The other end hung up, or never answered. A CQ that's taken sometimes
    /// does that instead of saying so.
    private func ended(_ why: String) {
        guard model == .cq, !handshake.version.isEmpty, !handshake.isDone else { return fail(why) }
        finish(.failure(AppError(.mixerTaken, "\(host):\(portNumber): \(why)")))
    }

    private func fail(_ why: String) { finish((keeps ? nil : result) ?? .failure(AppError(.namesNotRead, "\(host):\(portNumber): \(why)"))) }

    private func finish(_ r: Result<MixerSnapshot, AppError>) {
        guard !finished else { return }
        finished = true
        close()
        done(r)
    }

    private func close() {
        timers.forEach { $0.invalidate() }; timers = []
        connection?.cancel(); connection = nil
        if let udpSource { udpSource.cancel() } else if udp >= 0 { Net.close(udp) }      // its cancel handler closes the socket
        udpSource = nil; udp = -1
    }
    deinit { close() }

    /// The conversation starts with a port for meters, so there has to be one.
    /// When only names are wanted nothing reads it, and it's closed after a moment.
    private func openUDP() -> UInt16 {
        let s = Net.socket(stream: false)
        guard s >= 0 else { return 0 }
        var a = Net.address(0, 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, size) == 0 && getsockname(s, $0, &size) == 0 }
        }
        guard ok else { Net.close(s); return 0 }
        udp = s
        guard stay > 0 || keeps else { return UInt16(bigEndian: a.sin_port) }
        let source = DispatchSource.makeReadSource(fileDescriptor: s, queue: .main)
        source.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 2048)
            let n = recv(s, &buf, buf.count, Int32(MSG_DONTWAIT))
            if n > 0 { self?.onMeter(Array(buf.prefix(n))) }
        }
        source.setCancelHandler { Net.close(s) }
        source.resume()
        udpSource = source
        return UInt16(bigEndian: a.sin_port)
    }
}
