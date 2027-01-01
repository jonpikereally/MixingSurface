import Foundation

/// What one strip of the Extender should be showing.
struct StripView: Equatable {
    var top = ""
    var bottom = ""
    var colour = 0              // 0 off, 1 red, 2 green, 3 yellow, 4 blue, 5 magenta, 6 cyan, 7 white
    var fader: Int? = nil       // 14-bit position; nil leaves the motor alone
    var rec = false, solo = false, mute = false, select = false
    var ring: Int? = nil        // 1...11 around the knob, 6 in the middle; nil is dark
}

/// Physical MCU control surfaces supported by MixingSurface.
enum SurfaceModel: String, CaseIterable, Codable {
    case xTouchExtender = "xtouch_ext"
    case iconP1M = "icon_p1m"

    var title: String {
        switch self {
        case .xTouchExtender: return "Behringer X-Touch Extender"
        case .iconP1M: return "iCON P1-M + D4T"
        }
    }

    var shortTitle: String {
        switch self {
        case .xTouchExtender: return "X-Touch Extender"
        case .iconP1M: return "iCON P1-M"
        }
    }

    /// Mackie Control SysEx device ID: 0x15 = Extender, 0x14 = Main MCU unit.
    var deviceID: UInt8 {
        switch self {
        case .xTouchExtender: return 0x15
        case .iconP1M: return 0x14
        }
    }

    /// True when the hardware has a dedicated 9th motorized Master fader (Pitch Bend ch 9 / 0xE8).
    var hasMasterFader: Bool {
        self == .iconP1M
    }

    /// True when the hardware supports RTP-MIDI over Ethernet/Wi-Fi.
    var supportsNetwork: Bool {
        self == .xTouchExtender
    }
}

enum SurfaceEvent: Equatable {
    case touch(Int, Bool)
    case fader(Int, Int)
    case masterTouch(Bool)
    case masterFader(Int)
    case bank(Int)                          // -1 left, +1 right
    case channelStep(Int)                   // -1 left, +1 right
    case knob(Int, Int)                     // strip, clicks (+ is clockwise)
    case knobPress(Int, Bool)
    case rec(Int, Bool), solo(Int, Bool), mute(Int, Bool), select(Int, Bool)
}

/// Mackie Control (MCU) messages, spoken by the X-Touch Extender (0x15)
/// and iCON P1-M + D4T (0x14).
enum MCU {
    static let strips = 8
    /// A Mackie extender is device 15 (hex); the main unit is 14.
    static let extender: UInt8 = 0x15

    static func decode(_ m: [UInt8], model: SurfaceModel = .xTouchExtender) -> SurfaceEvent? {
        guard m.count >= 2 else { return nil }
        let kind = m[0] & 0xF0, ch = Int(m[0] & 0x0F)
        if kind == 0xE0, m.count == 3 {
            let pos = Int(m[2]) << 7 | Int(m[1])
            if ch < strips { return .fader(ch, pos) }
            if ch == 8 && model.hasMasterFader { return .masterFader(pos) }
            return nil
        }
        if kind == 0xB0, ch == 0, m.count == 3, (16..<24).contains(m[1]) {
            let n = Int(m[2] & 0x3F)
            return n == 0 ? nil : .knob(Int(m[1]) - 16, m[2] & 0x40 != 0 ? -n : n)
        }
        if kind == 0x90 || kind == 0x80, m.count == 3 {
            let down = kind == 0x90 && m[2] > 0, n = Int(m[1])
            if n == 112 && (ch == 0 || ch == 8) && model.hasMasterFader { return .masterTouch(down) }
            guard ch == 0 else { return nil }
            switch n {
            case 0..<8: return .rec(n, down)
            case 8..<16: return .solo(n - 8, down)
            case 16..<24: return .mute(n - 16, down)
            case 24..<32: return .select(n - 24, down)
            case 32..<40: return .knobPress(n - 32, down)
            case 0x2E: return down ? .bank(-1) : nil
            case 0x2F: return down ? .bank(1) : nil
            case 0x30: return down ? .channelStep(-1) : nil
            case 0x31: return down ? .channelStep(1) : nil
            case 104..<112: return .touch(n - 104, down)
            default: return nil
            }
        }
        return nil
    }

    static func fader(_ strip: Int, _ position: Int) -> [UInt8] {
        let p = min(max(position, 0), 0x3FFF)
        return [0xE0 | UInt8(strip & 7), UInt8(p & 0x7F), UInt8(p >> 7)]
    }
    static func masterFader(_ position: Int) -> [UInt8] {
        let p = min(max(position, 0), 0x3FFF)
        return [0xE8, UInt8(p & 0x7F), UInt8(p >> 7)]
    }
    static func led(_ note: Int, _ on: Bool) -> [UInt8] { [0x90, UInt8(note & 0x7F), on ? 0x7F : 0x00] }
    static func ring(_ strip: Int, _ position: Int?) -> [UInt8] {
        let v = position.map { UInt8(min(max($0, 1), 11)) | ($0 == 6 ? 0x40 : 0) } ?? 0
        return [0xB0, UInt8(0x30 + (strip & 7)), v]
    }
    /// 0 is dark, 1...12 climb from -42 to +12 dB, 14 is the clip light and 15
    /// puts it out. The Extender lets its meters fall by itself.
    static func meter(_ strip: Int, _ step: Int) -> [UInt8] { [0xD0, UInt8((strip & 7) << 4 | min(max(step, 0), 15))] }
    static let clip = 14, clipOff = 15
    /// 0 dB on an SQ's meters is -18 dBFS, and its own red Pk light comes on
    /// at -3 dBFS. The clip light here does the same.
    static func meterStep(db: Double) -> Int {
        if db >= 15 { return clip }
        return [-42, -36, -30, -24, -18, -12, -6, 0, 3, 6, 9, 12].lastIndex { db >= $0 }.map { $0 + 1 } ?? 0
    }
    /// 7 characters on one row of one strip.
    static func text(_ strip: Int, row: Int, _ s: String, model: SurfaceModel = .xTouchExtender) -> [UInt8] {
        [0xF0, 0x00, 0x00, 0x66, model.deviceID, 0x12, UInt8((strip & 7) * 7 + (row == 0 ? 0 : 56))] + ascii(s, 7) + [0xF7]
    }
    /// Scribble strip colours: Behringer X-Touch uses Mackie 0x72 with 0..7;
    /// iCON P1-M + D4T uses iCON RGB SysEx (`F0 00 02 4E 16 14` + 8 RGB triplets + `F7`).
    static func colours(_ c: [Int], model: SurfaceModel = .xTouchExtender) -> [UInt8] {
        switch model {
        case .xTouchExtender:
            return [0xF0, 0x00, 0x00, 0x66, model.deviceID, 0x72] + (0..<strips).map { UInt8(($0 < c.count ? c[$0] : 0) & 7) } + [0xF7]
        case .iconP1M:
            var out: [UInt8] = [0xF0, 0x00, 0x02, 0x4E, 0x16, 0x14]
            for i in 0..<strips {
                let idx = colorAt(c, i) & 7
                let rgb: (UInt8, UInt8, UInt8)
                switch idx {
                case 1: rgb = (0x7F, 0x00, 0x00)
                case 2: rgb = (0x00, 0x7F, 0x00)
                case 3: rgb = (0x7F, 0x64, 0x00)
                case 4: rgb = (0x00, 0x30, 0x7F)
                case 5: rgb = (0x7F, 0x00, 0x7F)
                case 6: rgb = (0x00, 0x7F, 0x7F)
                case 7: rgb = (0x7F, 0x7F, 0x7F)
                default: rgb = (0x00, 0x00, 0x00)
                }
                out.append(rgb.0); out.append(rgb.1); out.append(rgb.2)
            }
            out.append(0xF7)
            return out
        }
    }
    private static func colorAt(_ c: [Int], _ i: Int) -> Int { i < c.count ? c[i] : 0 }

    /// Standard MCU 2-character 7-segment assignment display (CC 0x4B left, CC 0x4A right).
    static func assignment(_ chars: String) -> [[UInt8]] {
        let b = ascii(chars.uppercased(), 2)
        return [[0xB0, 0x4B, b[0] & 0x3F], [0xB0, 0x4A, b[1] & 0x3F]]
    }

    /// Logic Control's "touchless movable faders". Once an Extender has been told where a
    /// fader belongs, it says nothing about moves it feels no finger on, unless this is on.
    /// It still doesn't report its motors' own moves.
    static func touchless(_ on: Bool, model: SurfaceModel = .xTouchExtender) -> [UInt8] {
        [0xF0, 0x00, 0x00, 0x66, model.deviceID, 0x0C, on ? 1 : 0, 0xF7]
    }

    /// Printable ASCII, cut or padded to `length`.
    static func ascii(_ text: String, _ length: Int) -> [UInt8] {
        let plain = text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "’", with: "'")
        var out = plain.unicodeScalars.map { (32..<127).contains($0.value) ? UInt8($0.value) : UInt8(ascii: "?") }
        if out.count > length { out = Array(out.prefix(length)) }
        return out + [UInt8](repeating: 0x20, count: length - out.count)
    }
}

/// Turns the wanted picture into messages, sending only what changed.
struct SurfacePainter {
    var model: SurfaceModel = .xTouchExtender
    private var shown: [StripView?] = Array(repeating: nil, count: MCU.strips)
    private var colours: [Int]?
    /// Where each fader is, and the last position the surface was told.
    /// It drives a fader back to what it was told soon after the finger lifts,
    /// so a move by hand has to be told back to it.
    private var motor: [Int?] = Array(repeating: nil, count: MCU.strips)
    private var told: [Int?] = Array(repeating: nil, count: MCU.strips)
    private var masterMotor: Int?
    private var masterTold: Int?
    private var lastAssignment: String?
    /// Smallest motor move worth sending (about 0.05% of the travel).
    static let slack = 8

    init(model: SurfaceModel = .xTouchExtender) {
        self.model = model
    }

    private static func near(_ at: Int?, _ f: Int) -> Bool {
        at.map { abs($0 - f) < slack && (f != 0 || $0 == 0) } ?? false
    }
    mutating func forget() {
        self = SurfacePainter(model: model)
    }
    /// The fader was moved by hand, so it isn't where the motor left it.
    mutating func moved(_ strip: Int, to position: Int?) { motor[strip] = position }
    mutating func movedMaster(to position: Int?) { masterMotor = position }

    /// `touched` strips keep their motors still.
    mutating func paint(_ views: [StripView], touched: [Bool], masterFader: Int? = nil, masterTouched: Bool = false, assignment: String? = nil) -> [(key: String, bytes: [UInt8])] {
        var out: [(String, [UInt8])] = []
        let wanted = views.map(\.colour)
        if wanted != colours { out.append(("colour", MCU.colours(wanted, model: model))); colours = wanted }
        for (i, v) in views.enumerated() where i < MCU.strips {
            let old = shown[i]
            if old?.top != v.top { out.append(("t\(i)", MCU.text(i, row: 0, v.top, model: model))) }
            if old?.bottom != v.bottom { out.append(("b\(i)", MCU.text(i, row: 1, v.bottom, model: model))) }
            if old?.rec != v.rec { out.append(("r\(i)", MCU.led(i, v.rec))) }
            if old?.solo != v.solo { out.append(("s\(i)", MCU.led(8 + i, v.solo))) }
            if old?.mute != v.mute { out.append(("m\(i)", MCU.led(16 + i, v.mute))) }
            if old?.select != v.select { out.append(("e\(i)", MCU.led(24 + i, v.select))) }
            if old == nil || old?.ring != v.ring { out.append(("k\(i)", MCU.ring(i, v.ring))) }
            if let f = v.fader, !touched[i] {
                if !Self.near(motor[i], f) || !Self.near(told[i], f) {
                    out.append(("f\(i)", MCU.fader(i, f)))
                    motor[i] = f; told[i] = f
                }
            }
            shown[i] = v
        }
        if model.hasMasterFader {
            if let mf = masterFader, !masterTouched, (!Self.near(masterMotor, mf) || !Self.near(masterTold, mf)) {
                out.append(("fm", MCU.masterFader(mf)))
                masterMotor = mf; masterTold = mf
            }
            if let assignment, assignment != lastAssignment {
                let msgs = MCU.assignment(assignment)
                out.append(("as0", msgs[0]))
                out.append(("as1", msgs[1]))
                lastAssignment = assignment
            }
        }
        return out
    }
}
