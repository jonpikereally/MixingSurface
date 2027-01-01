import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Exact fader taper extracted from the Violet Audio dMix 128 web UI (app.js)
/// and verified against Firmware 3.0.6 (`m.mix=0` <-> `%m.mix=0.7647058824`).
enum DMixFader {
    private static let xo = 0.0002676529517952372
    private static let yo = 23.90844819639692
    private static let zo = -26.23877598214595
    private static let qo = 12.195249692570245
    private static let so = -0.4878099877028098
    private static let q0 = 28.559933214452666
    private static let jo = 0.055

    private static let il = poly(jo)
    private static let sl = poly(1.0)
    private static let el = log(xo)

    private static func poly(_ t: Double) -> Double {
        t * (yo + t * (zo + (qo + so * t) * t))
    }
    private static func poly1(_ t: Double) -> Double {
        yo + t * (2.0 * zo + t * (3.0 * qo + 4.0 * so * t))
    }
    private static func poly2(_ t: Double) -> Double {
        2.0 * zo + t * (6.0 * qo + 12.0 * so * t)
    }

    static func db(normalized t: Double) -> Double {
        let clamped = min(max(t, 0.0), 1.0)
        if clamped <= 0.0 { return Levels.minusInfinity }
        let lin = xo * exp(poly(clamped)) * (clamped < jo ? sin(q0 * clamped) : 1.0)
        return lin < 1e-10 ? Levels.minusInfinity : 20.0 * log10(lin)
    }

    static func normalized(db: Double) -> Double {
        if db <= -140.0 { return 0.0 }
        if db >= 10.0 { return 1.0 }
        let n = db * (log(10.0) / 20.0) - el
        var i: Double
        if n >= il {
            i = jo + 0.945 * (n - il) / (sl - il)
            for _ in 0..<3 {
                let s = poly(i) - n
                let e = poly1(i)
                let h = poly2(i)
                let denom = e - s * h / (2.0 * e)
                if denom != 0 { i -= s / denom }
            }
        } else {
            i = exp(n) / q0
            if i < 1e-8 { i = 1e-8 }
            if i >= jo { i = jo - 1e-15 }
            for _ in 0..<3 {
                let sn = sin(q0 * i)
                let cs = cos(q0 * i)
                guard sn > 1e-12 else { break }
                let s = poly(i) + log(sn) - n
                let e = poly1(i) + q0 * cs / sn
                let h = poly2(i) - q0 * q0 / (sn * sn)
                let denom = e - s * h / (2.0 * e)
                if denom != 0 { i -= s / denom }
                if i < 1e-8 { i = 1e-8 }
                if i >= jo { i = jo - 1e-15 }
            }
        }
        return min(max(i, 0.0), 1.0)
    }

    /// 14-bit raw value (0...0x3FFF) maps linearly to normalized dMix fader travel (0.0...1.0),
    /// placing 0 dB at ~76.5% travel directly matching the X-Touch Extender scale.
    static func raw(db: Double) -> Int {
        Int((normalized(db: db) * Double(0x3FFF)).rounded())
    }

    static func db(raw: Int) -> Double {
        let r = min(max(raw, 0), 0x3FFF)
        return r == 0 ? Levels.minusInfinity : db(normalized: Double(r) / Double(0x3FFF))
    }

    static func position(raw: Int) -> Int {
        min(max(raw, 0), 0x3FFF)
    }

    static func raw(position: Int) -> Int {
        let p = min(max(position, 0), 0x3FFF)
        return p < 96 ? 0 : p
    }
}

/// Maps MixingSurface channels, buses, collision-free `Param` numbers, strip colours
/// and `MixerControl` settings to and from Violet Audio dMix 128 VSKP keys.
enum DMixMap {
    // High Param ranges avoid any overlap with SQ/CQ NRPN numbers (0x0000...0x7F7F).
    private static let muteBase    = 0x100000
    private static let levelBase   = 0x200000
    private static let panBase     = 0x300000
    private static let sendBase    = 0x400000
    private static let sendPanBase = 0x500000
    private static let busShift    = 6          // fits up to 64 buses (dMix has 44)
    private static let busMask     = (1 << busShift) - 1

    /// Channel slot order: i(128), s(12), r(12), lr(1), a(32), f(12), x(16), v(24) = 237 total.
    static func slot(of c: Channel) -> Int? {
        switch c {
        case .input(let n) where (1...128).contains(n): return n - 1
        case .group(let n) where (1...12).contains(n): return 128 + n - 1
        case .fxReturn(let n) where (1...12).contains(n): return 140 + n - 1
        case .lr: return 152
        case .aux(let n) where (1...32).contains(n): return 153 + n - 1
        case .fxSend(let n) where (1...12).contains(n): return 185 + n - 1
        case .matrix(let n) where (1...16).contains(n): return 197 + n - 1
        case .dca(let n) where (1...24).contains(n): return 213 + n - 1
        default: return nil
        }
    }

    static func channel(forSlot s: Int) -> Channel? {
        switch s {
        case 0..<128: return .input(s + 1)
        case 128..<140: return .group(s - 128 + 1)
        case 140..<152: return .fxReturn(s - 140 + 1)
        case 152: return .lr
        case 153..<185: return .aux(s - 153 + 1)
        case 185..<197: return .fxSend(s - 185 + 1)
        case 197..<213: return .matrix(s - 197 + 1)
        case 213..<237: return .dca(s - 213 + 1)
        default: return nil
        }
    }

    static func busIndex(of b: Bus) -> Int? {
        switch b {
        case .aux(let n) where (1...32).contains(n): return n - 1
        case .fx(let n) where (1...12).contains(n): return 32 + n - 1
        default: return nil
        }
    }

    static func bus(forIndex i: Int) -> Bus? {
        switch i {
        case 0..<32: return .aux(i + 1)
        case 32..<44: return .fx(i - 32 + 1)
        default: return nil
        }
    }

    static func muteParam(_ c: Channel) -> Param {
        Param(number: muteBase + (slot(of: c) ?? 0))
    }

    static func levelParam(_ c: Channel, to b: Bus? = nil) -> Param? {
        guard let s = slot(of: c) else { return nil }
        guard let b else { return Param(number: levelBase + s) }
        guard c.isSource, let bi = busIndex(of: b) else { return nil }
        return Param(number: sendBase + (s << busShift | bi))
    }

    static func panParam(_ c: Channel, to b: Bus? = nil) -> Param? {
        guard let s = slot(of: c) else { return nil }
        if let b {
            guard c.isSource, case .aux = b, let bi = busIndex(of: b) else { return nil }
            return Param(number: sendPanBase + (s << busShift | bi))
        }
        switch c {
        case .dca, .fxSend: return nil
        default: return Param(number: panBase + s)
        }
    }

    static func meaning(for p: Param) -> ParamLookup.Meaning? {
        let n = p.number
        if n >= muteBase && n < muteBase + 0x10000 {
            return channel(forSlot: n - muteBase).map { .mute($0) }
        }
        if n >= levelBase && n < levelBase + 0x10000 {
            return channel(forSlot: n - levelBase).map { .level($0, nil) }
        }
        if n >= panBase && n < panBase + 0x10000 {
            return channel(forSlot: n - panBase).map { .pan($0, nil) }
        }
        if n >= sendBase && n < sendBase + 0x10000 {
            let off = n - sendBase
            guard let c = channel(forSlot: off >> busShift), let b = bus(forIndex: off & busMask) else { return nil }
            return .level(c, b)
        }
        if n >= sendPanBase && n < sendPanBase + 0x10000 {
            let off = n - sendPanBase
            guard let c = channel(forSlot: off >> busShift), let b = bus(forIndex: off & busMask) else { return nil }
            return .pan(c, b)
        }
        return nil
    }

    static func channelPrefix(_ c: Channel) -> String? {
        switch c {
        case .input(let n) where (1...128).contains(n): return "i.\(n - 1)"
        case .aux(let n) where (1...32).contains(n): return "a.\(n - 1)"
        case .group(let n) where (1...12).contains(n): return "s.\(n - 1)"
        case .fxReturn(let n) where (1...12).contains(n): return "r.\(n - 1)"
        case .fxSend(let n) where (1...12).contains(n): return "f.\(n - 1)"
        case .matrix(let n) where (1...16).contains(n): return "x.\(n - 1)"
        case .dca(let n) where (1...24).contains(n): return "v.\(n - 1)"
        case .lr: return "m"
        default: return nil
        }
    }

    static func channel(fromPrefix s: String) -> Channel? {
        if s == "m" { return .lr }
        let parts = s.split(separator: ".")
        guard parts.count == 2, let idx = Int(parts[1]), idx >= 0 else { return nil }
        switch parts[0] {
        case "i" where idx < 128: return .input(idx + 1)
        case "a" where idx < 32: return .aux(idx + 1)
        case "s" where idx < 12: return .group(idx + 1)
        case "r" where idx < 12: return .fxReturn(idx + 1)
        case "f" where idx < 12: return .fxSend(idx + 1)
        case "x" where idx < 16: return .matrix(idx + 1)
        case "v" where idx < 24: return .dca(idx + 1)
        default: return nil
        }
    }

    static func vskpKey(for p: Param) -> String? {
        guard let m = meaning(for: p) else { return nil }
        switch m {
        case .mute(let c): return channelPrefix(c).map { "\($0).mute" }
        case .level(let c, nil): return channelPrefix(c).map { "\($0).mix" }
        case .pan(let c, nil): return channelPrefix(c).map { "\($0).pan" }
        case .level(let c, let b?):
            guard let pref = channelPrefix(c) else { return nil }
            switch b {
            case .aux(let n): return "\(pref).aux.\(n - 1).value"
            case .fx(let n): return "\(pref).fx.\(n - 1).value"
            }
        case .pan(let c, let b?):
            guard let pref = channelPrefix(c), case .aux(let n) = b else { return nil }
            return "\(pref).aux.\(n - 1).pan"
        }
    }

    static func parseParamKey(_ key: String) -> (Param, ParamLookup.Meaning)? {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return nil }
        let pref: String
        let rest: ArraySlice<String>
        if parts[0] == "m" {
            pref = "m"; rest = parts[1...]
        } else if parts.count >= 3 {
            pref = "\(parts[0]).\(parts[1])"; rest = parts[2...]
        } else {
            return nil
        }
        guard let c = channel(fromPrefix: pref) else { return nil }
        if rest.count == 1 {
            switch rest[rest.startIndex] {
            case "mix":
                guard let p = levelParam(c) else { return nil }
                return (p, .level(c, nil))
            case "mute":
                return (muteParam(c), .mute(c))
            case "pan":
                guard let p = panParam(c) else { return nil }
                return (p, .pan(c, nil))
            default: return nil
            }
        }
        if rest.count == 3 {
            let kind = rest[rest.startIndex]
            guard let idx = Int(rest[rest.startIndex + 1]), idx >= 0 else { return nil }
            let leaf = rest[rest.startIndex + 2]
            if kind == "aux", idx < 32 {
                let b = Bus.aux(idx + 1)
                if leaf == "value", let p = levelParam(c, to: b) { return (p, .level(c, b)) }
                if leaf == "pan", let p = panParam(c, to: b) { return (p, .pan(c, b)) }
            } else if kind == "fx", idx < 12, leaf == "value" {
                let b = Bus.fx(idx + 1)
                if let p = levelParam(c, to: b) { return (p, .level(c, b)) }
            }
        }
        return nil
    }

    static func encodeParamValue(_ p: Param, _ raw: Int) -> String? {
        guard let m = meaning(for: p) else { return nil }
        switch m {
        case .mute: return raw != 0 ? "1" : "0"
        case .level:
            let db = DMixFader.db(raw: raw)
            return db <= -140.0 ? "-200" : String(format: "%.2f", db)
        case .pan:
            let norm = min(max(Double(raw) / Double(Pan.full), 0.0), 1.0)
            return String(format: "%.4f", norm)
        }
    }

    static func decodeParamValue(_ m: ParamLookup.Meaning, _ raw: String) -> Int? {
        guard let val = Double(raw.trimmingCharacters(in: .whitespaces)) else { return nil }
        switch m {
        case .mute: return val >= 0.5 ? 1 : 0
        case .level: return DMixFader.raw(db: val)
        case .pan: return Int((min(max(val, 0.0), 1.0) * Double(Pan.full)).rounded())
        }
    }

    /// Maps dMix 128 user color index (`0..11`, from `Ln` in `app.js`) to X-Touch strip colour (`0..7`).
    static func colour(from index: Int) -> Int {
        switch index {
        case 1: return 1        // Red
        case 2, 3: return 3     // Orange / Yellow -> Yellow
        case 4, 5: return 2     // Lime / Green -> Green
        case 6: return 6        // Cyan
        case 7, 8: return 4     // Blue / Indigo -> Blue
        case 9, 10, 11: return 5 // Purple / Berry / Pink -> Magenta
        default: return 7       // White / default
        }
    }

    // MARK: Channel Processing (`MixerControl` <-> VSKP)

    private static let octaves: [Double] = [
        1.5, 1.4, 1.3, 1.2, 1.1, 1.0, 0.95, 0.9, 0.85, 0.8, 0.75, 0.7, 0.65, 0.6, 0.55, 0.5,
        0.45, 0.4, 1.0 / 3.0, 0.25, 0.2, 1.0 / 6.0, 1.0 / 7.0, 1.0 / 8.0, 1.0 / 9.0,
    ]
    private static let qTable: [Double] = octaves.map { bw in
        let p = pow(2.0, bw)
        return sqrt(p) / (p - 1.0)
    }

    static func q(forWidthStep step: Int) -> Double {
        let i = min(max(step - 1, 0), qTable.count - 1)
        return min(max(qTable[i], 0.1), 15.0)
    }

    static func widthStep(forQ q: Double) -> Int {
        let clamped = min(max(q, 0.1), 15.0)
        return (qTable.indices.min(by: { abs(qTable[$0] - clamped) < abs(qTable[$1] - clamped) }) ?? 0) + 1
    }

    static func controlKey(_ ctrl: MixerControl, on c: Channel) -> String? {
        guard let pref = channelPrefix(c) else { return nil }
        guard MixerControl.list(for: c, on: .dmix).contains(ctrl) else { return nil }
        switch ctrl {
        case .hpf: return "\(pref).eq.hp.bypass"
        case .hpfFreq: return "\(pref).eq.hp.freq"
        case .hpfSlope: return "\(pref).eq.hp.slope"
        case .gate: return "\(pref).gate.bypass"
        case .gateThreshold: return "\(pref).gate.thresh"
        case .gateDepth: return "\(pref).gate.depth"
        case .gateAttack: return "\(pref).gate.attack"
        case .gateHold: return "\(pref).gate.hold"
        case .gateRelease: return "\(pref).gate.release"
        case .comp: return "\(pref).comp.bypass"
        case .compThreshold: return "\(pref).comp.thresh"
        case .compRatio: return "\(pref).comp.ratio"
        case .compAttack: return "\(pref).comp.attack"
        case .compRelease: return "\(pref).comp.release"
        case .compGain: return "\(pref).comp.gain"
        case .eq: return "\(pref).eq.bypass"
        case .lfGain: return "\(pref).eq.b1.gain"
        case .lfFreq: return "\(pref).eq.b1.freq"
        case .lfWidth: return "\(pref).eq.b1.q"
        case .lfShape: return "\(pref).eq.b1.type"
        case .lmGain: return "\(pref).eq.b2.gain"
        case .lmFreq: return "\(pref).eq.b2.freq"
        case .lmWidth: return "\(pref).eq.b2.q"
        case .hmGain: return "\(pref).eq.b3.gain"
        case .hmFreq: return "\(pref).eq.b3.freq"
        case .hmWidth: return "\(pref).eq.b3.q"
        case .hfGain: return "\(pref).eq.b4.gain"
        case .hfFreq: return "\(pref).eq.b4.freq"
        case .hfWidth: return "\(pref).eq.b4.q"
        case .hfShape: return "\(pref).eq.b4.type"
        case .geq: return "\(pref).geq.bypass"
        default:
            guard let band = ctrl.band else { return nil }
            return "\(pref).geq.peak.\(band + 2)"       // dMix 31-band GEQ starts at 20, 25, 32 Hz
        }
    }

    static func parseControlKey(_ key: String) -> (Channel, MixerControl)? {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return nil }
        let pref: String
        let suffix: String
        if parts[0] == "m" {
            pref = "m"; suffix = parts[1...].joined(separator: ".")
        } else if parts.count >= 3 {
            pref = "\(parts[0]).\(parts[1])"; suffix = parts[2...].joined(separator: ".")
        } else {
            return nil
        }
        guard let c = channel(fromPrefix: pref) else { return nil }
        let ctrl: MixerControl?
        switch suffix {
        case "eq.hp.bypass": ctrl = .hpf
        case "eq.hp.freq": ctrl = .hpfFreq
        case "eq.hp.slope": ctrl = .hpfSlope
        case "gate.bypass": ctrl = .gate
        case "gate.thresh": ctrl = .gateThreshold
        case "gate.depth": ctrl = .gateDepth
        case "gate.attack": ctrl = .gateAttack
        case "gate.hold": ctrl = .gateHold
        case "gate.release": ctrl = .gateRelease
        case "comp.bypass": ctrl = .comp
        case "comp.thresh": ctrl = .compThreshold
        case "comp.ratio": ctrl = .compRatio
        case "comp.attack": ctrl = .compAttack
        case "comp.release": ctrl = .compRelease
        case "comp.gain": ctrl = .compGain
        case "eq.bypass": ctrl = .eq
        case "eq.b1.gain": ctrl = .lfGain
        case "eq.b1.freq": ctrl = .lfFreq
        case "eq.b1.q": ctrl = .lfWidth
        case "eq.b1.type": ctrl = .lfShape
        case "eq.b2.gain": ctrl = .lmGain
        case "eq.b2.freq": ctrl = .lmFreq
        case "eq.b2.q": ctrl = .lmWidth
        case "eq.b3.gain": ctrl = .hmGain
        case "eq.b3.freq": ctrl = .hmFreq
        case "eq.b3.q": ctrl = .hmWidth
        case "eq.b4.gain": ctrl = .hfGain
        case "eq.b4.freq": ctrl = .hfFreq
        case "eq.b4.q": ctrl = .hfWidth
        case "eq.b4.type": ctrl = .hfShape
        case "geq.bypass": ctrl = .geq
        default:
            if suffix.hasPrefix("geq.peak."), let n = Int(suffix.dropFirst("geq.peak.".count)) {
                let idx = n - 2
                ctrl = MixerControl.graphic.indices.contains(idx) ? MixerControl.graphic[idx] : nil
            } else {
                ctrl = nil
            }
        }
        guard let ctrl, MixerControl.list(for: c, on: .dmix).contains(ctrl) else { return nil }
        return (c, ctrl)
    }

    static func encodeControl(_ ctrl: MixerControl, _ v: Int) -> String? {
        switch ctrl {
        case .hpf, .gate, .comp, .eq, .geq:
            return v == 1 ? "0" : "1"                   // VSKP .bypass is inverted
        case .hpfFreq, .lfFreq, .lmFreq, .hmFreq, .hfFreq:
            let hz = min(max(MixerControl.hz(v), 20.0), 20000.0)
            return String(format: "%.2f", hz)
        case .hpfSlope:
            switch v { case 1: return "12"; case 2: return "18"; default: return "24" }
        case .gateThreshold, .compThreshold:
            let db = min(max(MixerControl.dB(v), -80.0), 0.0)
            return String(format: "%.2f", db)
        case .gateDepth:
            let db = -min(max(MixerControl.dB(v), 0.0), 100.0)
            return String(format: "%.2f", db)
        case .gateAttack, .compAttack:
            let ms = min(max(MixerControl.microseconds(v) / 1000.0, 0.5), 500.0)
            return String(format: "%.2f", ms)
        case .gateHold:
            let ms = min(max(MixerControl.microseconds(v) / 1000.0, 0.0), 500.0)
            return String(format: "%.2f", ms)
        case .gateRelease, .compRelease:
            let ms = min(max(MixerControl.microseconds(v) / 1000.0, 10.0), 2000.0)
            return String(format: "%.2f", ms)
        case .compRatio:
            return String(format: "%.2f", MixerControl.ratioValue(forStep: v))
        case .compGain:
            let db = min(max(MixerControl.dB(v), 0.0), 24.0)
            return String(format: "%.2f", db)
        case .lfGain, .lmGain, .hmGain, .hfGain:
            let db = min(max(MixerControl.dB(v), -15.0), 15.0)
            return String(format: "%.2f", db)
        case .lfWidth, .lmWidth, .hmWidth, .hfWidth:
            return String(format: "%.3f", q(forWidthStep: v))
        case .lfShape:
            switch v { case 0: return "bell"; case 6: return "lshelf"; case 11: return "hpf"; default: return nil }
        case .hfShape:
            switch v { case 0: return "bell"; case 7: return "hshelf"; case 10: return "lpf"; default: return nil }
        default:
            guard ctrl.band != nil else { return nil }
            let db = min(max(MixerControl.dB(v), -15.0), 15.0)
            return String(format: "%.2f", db)
        }
    }

    static func decodeControl(_ ctrl: MixerControl, _ raw: String) -> Int? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        switch ctrl {
        case .lfShape:
            switch s.lowercased() {
            case "bell": return 0
            case "lshelf", "shelf": return 6
            case "hpf": return 11
            default: return nil
            }
        case .hfShape:
            switch s.lowercased() {
            case "bell": return 0
            case "hshelf", "shelf": return 7
            case "lpf": return 10
            default: return nil
            }
        default: break
        }
        guard let val = Double(s) else { return nil }
        switch ctrl {
        case .hpf, .gate, .comp, .eq, .geq:
            return val >= 0.5 ? 0 : 1                   // VSKP .bypass is inverted
        case .hpfFreq, .lfFreq, .lmFreq, .hmFreq, .hfFreq:
            let r = ctrl.range
            return min(max(MixerControl.raw(hz: max(val, 1.0)), r.lowerBound), r.upperBound)
        case .hpfSlope:
            if val <= 12.5 { return 1 }
            if val <= 18.5 { return 2 }
            return 3
        case .gateThreshold, .compThreshold, .compGain, .lfGain, .lmGain, .hmGain, .hfGain:
            let r = ctrl.range
            return min(max(MixerControl.raw(dB: val), r.lowerBound), r.upperBound)
        case .gateDepth:
            let r = ctrl.range
            return min(max(MixerControl.raw(dB: -val), r.lowerBound), r.upperBound)
        case .gateAttack, .gateHold, .gateRelease, .compAttack, .compRelease:
            let r = ctrl.range
            return min(max(MixerControl.raw(microseconds: max(val, 0.001) * 1000.0), r.lowerBound), r.upperBound)
        case .compRatio:
            return MixerControl.ratioStep(forValue: val)
        case .lfWidth, .lmWidth, .hmWidth, .hfWidth:
            return widthStep(forQ: val)
        default:
            guard ctrl.band != nil else { return nil }
            let r = ctrl.range
            return min(max(MixerControl.raw(dB: val), r.lowerBound), r.upperBound)
        }
    }
}

/// VSKP (Violet Simple Key Protocol) client over TCP port 1703.
/// Main-thread callbacks, non-blocking network via `TCPStream`.
final class DMixLink {
    static let port: UInt16 = 1703
    static let ownPort: UInt16 = 21703

    enum State: Equatable { case off, connecting, up }

    var onUp: () -> Void = {}
    var onDown: () -> Void = {}
    var onParam: (Param, Int, [UInt8]) -> Void = { _, _, _ in }
    var onLabel: (String, Layout.Label) -> Void = { _, _ in }
    var onSolo: (Channel, Bool) -> Void = { _, _ in }
    var onSetting: (MixerControl, Channel, Int) -> Void = { _, _, _ in }
    var onPairs: (Set<Int>) -> Void = { _ in }
    var onScene: (String) -> Void = { _ in }
    var onReply: () -> Void = {}
    var onProblem: (AppError) -> Void = { _ in }
    var onAuxLink: (Int, Int) -> Void = { _, _ in }
    var onAuxMaster: (Int, Double) -> Void = { _, _ in }
    var onAuxMute: (Int, Bool) -> Void = { _, _ in }
    var onAuxSendLevel: (Channel, Int, Double) -> Void = { _, _, _ in }
    var onAuxSendMute: (Channel, Int, Bool) -> Void = { _, _, _ in }
    var onAuxSendPan: (Channel, Int, Double) -> Void = { _, _, _ in }

    var from: UInt16 = 0
    var readsNames = true {
        didSet {
            guard readsNames != oldValue, state == .up else { return }
            syncSubscriptions()
        }
    }
    var personalMixEnabled = false {
        didSet {
            guard personalMixEnabled != oldValue, state == .up else { return }
            syncSubscriptions()
        }
    }
    var activeAuxes: Set<Int> = [] {
        didSet {
            guard activeAuxes != oldValue, state == .up else { return }
            syncSubscriptions()
        }
    }

    private(set) var state = State.off
    private(set) var host = ""
    private var portNumber = DMixLink.port
    private var connection: TCPStream?
    private var outbox = Outbox()
    private var flushing = false
    private var retry: DispatchWorkItem?
    private var giveUp: DispatchWorkItem?
    private var failures = 0
    private var upAt: TimeInterval = 0
    private var quickDrops = 0
    private var lineBuffer = ""

    private var desiredParams: Set<Param> = []
    private var desiredChannels: Set<Channel> = []
    private var subscribedKeys: Set<String> = []
    private var labelCache: [String: (name: String?, colour: Int?)] = [:]
    private var rightHalves: Set<Int> = []
    private var lastScene = ""

    func start(host: String, port: UInt16 = DMixLink.port) {
        stop()
        self.host = host
        portNumber = port
        failures = 0; quickDrops = 0
        guard MixerLink.isAddress(host) else { onProblem(AppError(.badAddress, host)); return }
        connect()
    }

    func stop() {
        retry?.cancel(); retry = nil
        drop()
        state = .off
    }

    func restart(after delay: TimeInterval = 0.5) {
        guard state != .off else { return }
        drop()
        again(in: delay)
    }

    func watch(params: [Param], channels: [Channel]) {
        desiredParams = Set(params)
        desiredChannels = Set(channels)
        if state == .up { syncSubscriptions() }
    }

    func ping() {
        guard state == .up else { return }
        sendRaw("?version.fw\n", key: "ping")
    }

    func send(param p: Param, value v: Int) -> [UInt8]? {
        guard state == .up, let key = DMixMap.vskpKey(for: p), let val = DMixMap.encodeParamValue(p, v) else { return nil }
        let line = "\(key)=\(val)\n"
        sendRaw(line, key: "set:\(key)")
        return Array(line.dropLast().utf8)
    }

    func setSolo(_ c: Channel, _ on: Bool) -> [UInt8]? {
        guard state == .up, let pref = DMixMap.channelPrefix(c) else { return nil }
        let line = "\(pref).solo=\(on ? 1 : 0)\n"
        sendRaw(line, key: "solo:\(pref)")
        return Array(line.dropLast().utf8)
    }

    func setControl(_ ctrl: MixerControl, _ c: Channel, _ v: Int) -> [UInt8]? {
        guard state == .up, let key = DMixMap.controlKey(ctrl, on: c), let val = DMixMap.encodeControl(ctrl, v) else { return nil }
        let line = "\(key)=\(val)\n"
        sendRaw(line, key: "ctrl:\(key)")
        return Array(line.dropLast().utf8)
    }

    // MARK: Strictly scoped Personal Mix Aux writers

    private func isAuxSource(_ c: Channel) -> Bool {
        switch c {
        case .input(let n): return (1...128).contains(n)
        case .group(let n): return (1...12).contains(n)
        case .fxReturn(let n): return (1...12).contains(n)
        default: return false
        }
    }

    private static func formatDMixDB(_ db: Double) -> String {
        db <= -140.0 ? "-200" : String(format: "%.2f", min(max(db, -140.0), 10.0))
    }

    func sendAuxLevel(source: Channel, auxIndex: Int, db: Double) -> [UInt8]? {
        guard state == .up, (0..<32).contains(auxIndex), isAuxSource(source), let pref = DMixMap.channelPrefix(source) else { return nil }
        let key = "\(pref).aux.\(auxIndex).value"
        let line = "\(key)=\(Self.formatDMixDB(db))\n"
        sendRaw(line, key: "pmix:\(key)")
        return Array(line.dropLast().utf8)
    }

    func sendAuxMute(source: Channel, auxIndex: Int, muted: Bool) -> [UInt8]? {
        guard state == .up, (0..<32).contains(auxIndex), isAuxSource(source), let pref = DMixMap.channelPrefix(source) else { return nil }
        let key = "\(pref).aux.\(auxIndex).mute"
        let line = "\(key)=\(muted ? 1 : 0)\n"
        sendRaw(line, key: "pmix:\(key)")
        return Array(line.dropLast().utf8)
    }

    func sendAuxPan(source: Channel, auxIndex: Int, pan: Double) -> [UInt8]? {
        guard state == .up, (0..<32).contains(auxIndex), isAuxSource(source), let pref = DMixMap.channelPrefix(source) else { return nil }
        let clamped = min(max(pan, 0.0), 1.0)
        let key = "\(pref).aux.\(auxIndex).pan"
        let line = "\(key)=\(String(format: "%.4f", clamped))\n"
        sendRaw(line, key: "pmix:\(key)")
        return Array(line.dropLast().utf8)
    }

    func sendAuxMaster(auxIndex: Int, db: Double) -> [UInt8]? {
        guard state == .up, (0..<32).contains(auxIndex) else { return nil }
        let key = "a.\(auxIndex).mix"
        let line = "\(key)=\(Self.formatDMixDB(db))\n"
        sendRaw(line, key: "pmix:\(key)")
        return Array(line.dropLast().utf8)
    }

    func sendAuxMasterMute(auxIndex: Int, muted: Bool) -> [UInt8]? {
        guard state == .up, (0..<32).contains(auxIndex) else { return nil }
        let key = "a.\(auxIndex).mute"
        let line = "\(key)=\(muted ? 1 : 0)\n"
        sendRaw(line, key: "pmix:\(key)")
        return Array(line.dropLast().utf8)
    }

    private func sendRaw(_ text: String, key: String? = nil) {
        guard state == .up else { return }
        outbox.add(Array(text.utf8), key: key)
        guard !flushing else { return }
        flushing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushing = false
        guard state == .up, let c = connection, !outbox.isEmpty else { return }
        c.send(outbox.take(128).flatMap { $0 })
        if !outbox.isEmpty {
            flushing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.flush() }
        }
    }

    private func drop() {
        giveUp?.cancel(); giveUp = nil
        let wasUp = state == .up
        if let c = connection {
            connection = nil
            c.cancel()
        }
        outbox.clear()
        lineBuffer = ""
        subscribedKeys = []
        labelCache = [:]
        rightHalves = []
        lastScene = ""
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
            self.subscribedKeys = []
            self.labelCache = [:]
            self.rightHalves = []
            self.lastScene = ""
            self.onUp()
            self.sendRaw("?version.fw\n", key: "ping")
            self.syncSubscriptions()
        }
        c.onBytes = { [weak self, weak c] bytes in
            guard let self, let c, c === self.connection else { return }
            self.consume(bytes)
        }
        c.onEnd = { [weak self, weak c] end in
            guard let self, let c, c === self.connection else { return }
            if self.state == .up { self.lost(end.why) } else { self.failed(end) }
        }
        c.start()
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
            again(in: 15)
        } else { again(in: 1) }
    }

    private func syncSubscriptions() {
        var wanted: Set<String> = [
            "show", "snapshot",
            "i.*.linkedLR",
            "i.*.solo", "a.*.solo", "s.*.solo", "r.*.solo", "f.*.solo", "x.*.solo", "v.*.solo", "m.solo",
        ]
        if readsNames {
            for p in ["i", "a", "s", "r", "f", "x", "v"] {
                wanted.insert("\(p).*.name")
                wanted.insert("\(p).*.color")
            }
            wanted.insert("m.name")
            wanted.insert("m.color")
        }
        if personalMixEnabled {
            for k in ["a.*.name", "a.*.color", "a.*.mix", "a.*.mute", "a.*.linkedLR",
                      "i.*.name", "i.*.color", "i.*.linkedLR",
                      "s.*.name", "s.*.color", "r.*.name", "r.*.color"] {
                wanted.insert(k)
            }
            for a in activeAuxes where (0..<32).contains(a) {
                for p in ["i", "s", "r"] {
                    wanted.insert("\(p).*.aux.\(a).value")
                    wanted.insert("\(p).*.aux.\(a).mute")
                    wanted.insert("\(p).*.aux.\(a).pan")
                }
            }
        }
        for p in desiredParams {
            if let k = DMixMap.vskpKey(for: p) { wanted.insert(k) }
        }
        for c in desiredChannels {
            for ctrl in MixerControl.list(for: c, on: .dmix) {
                if let k = DMixMap.controlKey(ctrl, on: c) { wanted.insert(k) }
            }
        }
        let remove = subscribedKeys.subtracting(wanted).sorted()
        let add = wanted.subtracting(subscribedKeys).sorted()
        subscribedKeys = wanted
        if !remove.isEmpty {
            for chunk in stride(from: 0, to: remove.count, by: 24) {
                let batch = remove[chunk..<min(chunk + 24, remove.count)].map { "-\($0)" }.joined(separator: "\n") + "\n"
                sendRaw(batch)
            }
        }
        if !add.isEmpty {
            for chunk in stride(from: 0, to: add.count, by: 24) {
                let batch = add[chunk..<min(chunk + 24, add.count)].map { "+\($0)" }.joined(separator: "\n") + "\n"
                sendRaw(batch)
            }
        }
    }

    private func consume(_ bytes: [UInt8]) {
        guard let chunk = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) else { return }
        lineBuffer += chunk
        while let nl = lineBuffer.firstIndex(of: "\n") {
            let line = String(lineBuffer[..<nl]).replacingOccurrences(of: "\r", with: "")
            lineBuffer.removeSubrange(...nl)
            handleLine(line)
        }
    }

    private func handleLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("??") else { return }
        onReply()
        guard let eq = trimmed.firstIndex(of: "=") else { return }
        let key = String(trimmed[..<eq])
        let value = String(trimmed[trimmed.index(after: eq)...])
        let rawBytes = Array(trimmed.utf8)

        if key == "snapshot" || key == "show" {
            let clean = value.trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty, clean != lastScene {
                lastScene = clean
                onScene(clean)
            }
            return
        }
        if key == "version.fw" { return }

        if key.hasSuffix(".name") {
            let pref = String(key.dropLast(".name".count))
            if let c = DMixMap.channel(fromPrefix: pref) {
                var entry = labelCache[c.id] ?? (nil, nil)
                entry.name = value.replacingOccurrences(of: "<NL>", with: " ")
                labelCache[c.id] = entry
                onLabel(c.id, Layout.Label(name: entry.name ?? "", colour: entry.colour))
            }
            return
        }
        if key.hasSuffix(".color") {
            let pref = String(key.dropLast(".color".count))
            if let c = DMixMap.channel(fromPrefix: pref), let idx = Double(value) {
                var entry = labelCache[c.id] ?? (nil, nil)
                entry.colour = DMixMap.colour(from: Int(idx.rounded()))
                labelCache[c.id] = entry
                onLabel(c.id, Layout.Label(name: entry.name ?? "", colour: entry.colour))
            }
            return
        }
        if key.hasSuffix(".solo") {
            let pref = String(key.dropLast(".solo".count))
            if let c = DMixMap.channel(fromPrefix: pref), let v = Double(value) {
                onSolo(c, v >= 0.5)
            }
            return
        }
        if key.hasSuffix(".linkedLR") {
            let pref = String(key.dropLast(".linkedLR".count))
            if let c = DMixMap.channel(fromPrefix: pref), let v = Double(value) {
                let mode = Int(v.rounded())
                if case .input(let n) = c {
                    let isRight = mode == 2
                    let changed = isRight ? rightHalves.insert(n).inserted : (rightHalves.remove(n) != nil)
                    if changed { onPairs(rightHalves) }
                } else if case .aux(let n) = c {
                    onAuxLink(n - 1, mode)
                }
            }
            return
        }
        if let (p, meaning) = DMixMap.parseParamKey(key), let decoded = DMixMap.decodeParamValue(meaning, value) {
            if let val = Double(value.trimmingCharacters(in: .whitespaces)) {
                switch meaning {
                case .level(.aux(let n), nil):
                    onAuxMaster(n - 1, val <= -140.0 ? Levels.minusInfinity : val)
                case .mute(.aux(let n)):
                    onAuxMute(n - 1, val >= 0.5)
                case .level(let src, .aux(let n)?) where isAuxSource(src):
                    onAuxSendLevel(src, n - 1, val <= -140.0 ? Levels.minusInfinity : val)
                case .pan(let src, .aux(let n)?) where isAuxSource(src):
                    onAuxSendPan(src, n - 1, min(max(val, 0.0), 1.0))
                default:
                    break
                }
            }
            onParam(p, decoded, rawBytes)
            return
        }
        if key.contains(".aux."), key.hasSuffix(".mute") {
            let parts = key.split(separator: ".").map(String.init)
            if parts.count == 5, parts[2] == "aux", parts[4] == "mute",
               let idx = Int(parts[3]), (0..<32).contains(idx),
               let c = DMixMap.channel(fromPrefix: "\(parts[0]).\(parts[1])"), isAuxSource(c),
               let val = Double(value.trimmingCharacters(in: .whitespaces)) {
                onAuxSendMute(c, idx, val >= 0.5)
                return
            }
        }
        if let (c, ctrl) = DMixMap.parseControlKey(key), let decoded = DMixMap.decodeControl(ctrl, value) {
            onSetting(ctrl, c, decoded)
        }
    }
}

/// Socket.IO v4 / WebSocket client (TCP port 80) for live dMix 128 VU meters
/// and bidirectional `SELECT_CHANNEL` sync with the dMix web UI.
/// Never sends `INIT`, keeping startup and memory lightweight.
final class DMixMetersLink {
    static let port: UInt16 = 80

    var onMeter: (MixerMeters) -> Void = { _ in }
    var onSelected: (Channel) -> Void = { _ in }
    var onStatus: (Bool) -> Void = { _ in }

    private(set) var host = ""
    private var portNumber: UInt16 = DMixMetersLink.port
    private var connection: TCPStream?
    private var active = false
    private var upgraded = false
    private var connected = false
    private var retry: DispatchWorkItem?
    private var recvBuf: [UInt8] = []
    private var textFrag = ""
    private var inTextFrag = false
    private var failures = 0

    func start(host: String, port: UInt16 = DMixMetersLink.port) {
        stop()
        guard MixerLink.isAddress(host) else { return }
        self.host = host
        self.portNumber = port
        active = true
        failures = 0
        connect()
    }

    func stop() {
        active = false
        retry?.cancel(); retry = nil
        drop()
    }

    @discardableResult
    func select(_ c: Channel) -> Bool {
        guard connected, let pref = DMixMap.channelPrefix(c) else { return false }
        sendText("42[\"message\",{\"cmd\":\"SELECT_CHANNEL\",\"args\":{\"channel\":\"\(pref)\"}}]")
        return true
    }

    private func drop() {
        let wasConnected = connected
        upgraded = false
        connected = false
        recvBuf = []
        textFrag = ""
        inTextFrag = false
        if let c = connection {
            connection = nil
            c.cancel()
        }
        if wasConnected { onStatus(false) }
    }

    private func again() {
        guard active else { return }
        failures += 1
        let delay = min(Double(failures) * 2.0, 10.0)
        retry?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.connect() }
        retry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func connect() {
        guard active else { return }
        retry = nil
        let c = TCPStream(host: host, port: portNumber, keepAlive: true, from: 0)
        connection = c
        c.onReady = { [weak self, weak c] in
            guard let self, let c, c === self.connection else { return }
            let keyBytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
            let key = Data(keyBytes).base64EncodedString()
            let req = "GET /socket.io/?EIO=4&transport=websocket HTTP/1.1\r\n"
                + "Host: \(self.host)\r\n"
                + "Upgrade: websocket\r\n"
                + "Connection: Upgrade\r\n"
                + "Sec-WebSocket-Key: \(key)\r\n"
                + "Sec-WebSocket-Version: 13\r\n\r\n"
            c.send(Array(req.utf8))
        }
        c.onBytes = { [weak self, weak c] bytes in
            guard let self, let c, c === self.connection else { return }
            self.consume(bytes)
        }
        c.onEnd = { [weak self, weak c] _ in
            guard let self, let c, c === self.connection else { return }
            self.drop()
            self.again()
        }
        c.start()
    }

    private func consume(_ bytes: [UInt8]) {
        recvBuf += bytes
        if !upgraded {
            let marker: [UInt8] = [0x0D, 0x0A, 0x0D, 0x0A]
            guard let range = findBytes(marker, in: recvBuf) else {
                if recvBuf.count > 16384 { drop(); again() }
                return
            }
            let head = String(decoding: recvBuf[..<range.lowerBound], as: UTF8.self)
            recvBuf.removeFirst(range.upperBound)
            guard head.lowercased().contains("101 ") || head.lowercased().contains("101\r") else {
                drop(); again(); return
            }
            upgraded = true
            failures = 0
        }
        drainFrames()
    }

    private func findBytes(_ needle: [UInt8], in haystack: [UInt8]) -> Range<Int>? {
        guard haystack.count >= needle.count else { return nil }
        for i in 0...(haystack.count - needle.count) {
            if haystack[i] == needle[0] && haystack[i..<(i + needle.count)].elementsEqual(needle) {
                return i..<(i + needle.count)
            }
        }
        return nil
    }

    private func drainFrames() {
        while recvBuf.count >= 2 {
            let b0 = recvBuf[0], b1 = recvBuf[1]
            let fin = (b0 & 0x80) != 0
            let opcode = b0 & 0x0F
            let masked = (b1 & 0x80) != 0
            var length = UInt64(b1 & 0x7F)
            var offset = 2
            if length == 126 {
                guard recvBuf.count >= 4 else { return }
                length = UInt64(recvBuf[2]) << 8 | UInt64(recvBuf[3])
                offset = 4
            } else if length == 127 {
                guard recvBuf.count >= 10 else { return }
                length = 0
                for i in 0..<8 { length = (length << 8) | UInt64(recvBuf[2 + i]) }
                offset = 10
            }
            let maskLen = masked ? 4 : 0
            guard length <= 1_048_576 else { drop(); again(); return }
            let need = offset + maskLen + Int(length)
            guard recvBuf.count >= need else { return }
            var payload = Array(recvBuf[(offset + maskLen)..<need])
            if masked {
                let mask = Array(recvBuf[offset..<(offset + 4)])
                for i in payload.indices { payload[i] ^= mask[i & 3] }
            }
            recvBuf.removeFirst(need)

            switch opcode {
            case 0x01:
                let s = String(decoding: payload, as: UTF8.self)
                if fin { handleSocketMessage(s) }
                else { textFrag = s; inTextFrag = true }
            case 0x00:
                if inTextFrag {
                    textFrag += String(decoding: payload, as: UTF8.self)
                    if fin { let whole = textFrag; textFrag = ""; inTextFrag = false; handleSocketMessage(whole) }
                }
            case 0x08:
                drop(); again(); return
            case 0x09:
                sendFrame(opcode: 0x0A, payload: payload)
            default:
                break
            }
        }
    }

    private func handleSocketMessage(_ s: String) {
        if s.hasPrefix("0") {
            sendText("40")
        } else if s == "2" {
            sendText("3")
        } else if s.hasPrefix("40") {
            if !connected { connected = true; onStatus(true) }
        } else if s.hasPrefix("42") {
            if !connected { connected = true; onStatus(true) }
            guard let jsonStart = s.firstIndex(of: "["),
                  let data = String(s[jsonStart...]).data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  arr.count >= 2,
                  let msg = arr[1] as? [String: Any],
                  let cmd = msg["cmd"] as? String else { return }
            if cmd == "VU", let vuDict = msg["data"] as? [String: Any] {
                var parsed: [String: Data] = [:]
                for (k, v) in vuDict {
                    if let str = v as? String, !str.isEmpty, let d = Data(base64Encoded: str) {
                        parsed[k] = d
                    }
                }
                if let m = MixerMeters(dmixVU: parsed) { onMeter(m) }
            } else if cmd == "SELECT_CHANNEL" {
                let args = msg["args"] as? [String: Any]
                if let id = (args?["channel"] as? String) ?? (msg["channel"] as? String),
                   let c = DMixMap.channel(fromPrefix: id) {
                    onSelected(c)
                }
            } else if cmd == "SYNC_ID" {
                let args = msg["args"] as? [String: Any]
                if let id = (args?["strip"] as? String) ?? (msg["strip"] as? String),
                   let c = DMixMap.channel(fromPrefix: id) {
                    onSelected(c)
                }
            }
        }
    }

    private func sendText(_ s: String) {
        sendFrame(opcode: 0x01, payload: Array(s.utf8))
    }

    private func sendFrame(opcode: UInt8, payload: [UInt8]) {
        guard let c = connection else { return }
        var frame: [UInt8] = [0x80 | opcode]
        let len = payload.count
        if len < 126 {
            frame.append(0x80 | UInt8(len))
        } else if len <= 0xFFFF {
            frame.append(0x80 | 126)
            frame.append(UInt8((len >> 8) & 0xFF))
            frame.append(UInt8(len & 0xFF))
        } else {
            frame.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((UInt64(len) >> UInt64(shift)) & 0xFF))
            }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        frame += mask
        var masked = payload
        for i in masked.indices { masked[i] ^= mask[i & 3] }
        frame += masked
        c.send(frame)
    }
}

/// Strictly read-only diagnostic probe for `--dmix-probe <address>`.
enum DMixProbe {
    static func run(_ args: [String]) -> Never {
        guard let host = args.first, MixerLink.isAddress(host) else {
            print("Use: MixingSurface --dmix-probe <address>")
            exit(1)
        }
        let env = ProcessInfo.processInfo.environment
        let vskpPort = env["MS_PROBE_DMIX_PORT"].flatMap(UInt16.init) ?? DMixLink.port
        let webPort = env["MS_PROBE_DMIX_WEB_PORT"].flatMap(UInt16.init) ?? DMixMetersLink.port
        setvbuf(stdout, nil, _IOLBF, 0)
        print("Probing Violet Audio dMix 128 at \(host) (VSKP TCP \(vskpPort), WebSocket TCP \(webPort)) — read-only...")

        var fw = "", gotReply = false, done = false, failReason: String?
        var lines: [String] = []
        var buf = ""
        let tcp = TCPStream(host: host, port: vskpPort, keepAlive: false)
        tcp.onReady = {
            let queries = [
                "?version.fw",
                "??i.0.mix", "??m.mix",
                "?i.0.mix", "?%i.0.mix", "?m.mix", "?%m.mix",
                "?i.*.mix", "?a.*.mix", "?s.*.mix", "?r.*.mix", "?f.*.mix", "?x.*.mix", "?v.*.mix",
                "quit",
            ]
            tcp.send(Array((queries.joined(separator: "\n") + "\n").utf8))
        }
        tcp.onBytes = { bytes in
            buf += String(decoding: bytes, as: UTF8.self)
            while let nl = buf.firstIndex(of: "\n") {
                let line = String(buf[..<nl]).replacingOccurrences(of: "\r", with: "")
                buf.removeSubrange(...nl)
                if !line.isEmpty {
                    gotReply = true
                    lines.append(line)
                    if line.hasPrefix("version.fw=") { fw = String(line.dropFirst("version.fw=".count)) }
                }
            }
        }
        tcp.onEnd = { end in
            if !gotReply { failReason = end.why }
            done = true
        }
        tcp.start()
        let deadline = Date().addingTimeInterval(5)
        while !done && Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        tcp.cancel()

        if !gotReply {
            print("FAIL: VSKP did not answer (\(failReason ?? "timeout")).")
            exit(1)
        }
        func count(_ prefix: String) -> Int {
            Set(lines.compactMap { line -> String? in
                guard line.hasPrefix("\(prefix)."), let eq = line.firstIndex(of: "=") else { return nil }
                let key = String(line[..<eq])
                return key.hasSuffix(".mix") ? key : nil
            }).count
        }
        print("Firmware: \(fw.isEmpty ? "(unknown)" : fw)")
        print("Channels: inputs=\(count("i")) aux=\(count("a")) sub=\(count("s")) fxr=\(count("r")) fx=\(count("f")) mtx=\(count("x")) vca=\(count("v"))")
        for sample in ["i.0.mix=", "%i.0.mix=", "m.mix=", "%m.mix=", "??i.0.mix ", "??m.mix "] {
            if let l = lines.first(where: { $0.hasPrefix(sample) }) { print("  \(l)") }
        }

        // Brief read-only WebSocket VU meter check
        var vuPackets = 0, wsUp = false
        let meters = DMixMetersLink()
        meters.onStatus = { if $0 { wsUp = true } }
        meters.onMeter = { _ in vuPackets += 1 }
        meters.start(host: host, port: webPort)
        let vuEnd = Date().addingTimeInterval(1.5)
        while Date() < vuEnd && vuPackets < 5 {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        meters.stop()
        print("WebSocket port \(webPort): \(wsUp ? "connected" : "not connected"), VU packets seen: \(vuPackets)")
        print("Read-only probe OK.")
        exit(0)
    }
}
