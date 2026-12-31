import Foundation

/// The settings of a channel that the app can change over the mixer's own
/// protocol, on an input, an aux (an output on a CQ) or LR. Each is a number
/// in the mixer's own units, which are the same on both: one byte for a switch
/// or a list to pick from, else 16 bits. PROTOCOL.md says which have been tried
/// on a real mixer.
enum MixerControl: String, CaseIterable {
    case hpf, gate, comp, eq
    case hpfFreq, gateThreshold, compThreshold
    case lfGain, lfFreq, lmGain, lmFreq, hmGain, hmFreq, hfGain, hfFreq
    case hpfSlope, gateDepth, gateAttack, gateHold, gateRelease
    case compRatio, compAttack, compRelease, compGain
    case lmWidth, hmWidth
    case lfWidth, hfWidth, lfShape, hfShape
    case geq
    // The graphic EQ's 28 bands, in the mixer's order. After the g is what the display calls each.
    case g31, g40, g50, g63, g80, g100, g125, g160, g200, g250, g315, g400, g500, g630
    case g800, g1k, g1k2, g1k6, g2k, g2k5, g3k1, g4k, g5k, g6k3, g8k, g10k, g12k, g16k

    enum Kind { case toggle, dB, frequency, time, slope, ratio, width, shape }

    static let graphic = Array(allCases.drop { $0 != .g31 })
    /// Which graphic EQ band this is, from 0.
    var band: Int? { Self.graphic.firstIndex(of: self) }
    var label: String { String(rawValue.dropFirst()) }

    private static let inputs = allCases.filter { $0 != .geq && $0.band == nil }
    private static let mixes = allCases.filter { ![.hpf, .hpfFreq, .hpfSlope, .gate, .gateThreshold, .gateDepth, .gateAttack, .gateHold, .gateRelease].contains($0) }
    private static let cqInputs = allCases.filter { $0.onCQ(.input(1)) != nil }
    private static let cqMixes = allCases.filter { $0.onCQ(.lr) != nil }
    /// What a channel has; empty for one that can't be opened.
    static func list(for c: Channel, on m: MixerModel) -> [MixerControl] {
        switch (m, c) {
        case (.sq, .input), (.dmix, .input): return inputs
        case (.sq, .aux), (.sq, .lr): return mixes
        case (.cq, .input): return cqInputs
        case (.cq, .aux), (.cq, .lr): return cqMixes
        case (.dmix, .aux), (.dmix, .lr), (.dmix, .group), (.dmix, .matrix): return mixes
        default: return []
        }
    }
    /// Shown but never changed. An aux's compressor is often the limiter that
    /// protects someone's ears.
    func locked(on c: Channel) -> Bool {
        guard case .aux = c else { return false }
        return [.comp, .compThreshold, .compRatio, .compAttack, .compRelease, .compGain].contains(self)
    }

    /// Where a CQ keeps it and what its message is, for the ones that are known.
    /// The EQ of an output or LR is in the same place as an input's, but its
    /// messages start differently.
    private func onCQ(_ c: Channel) -> Spot? {
        var mix = true
        if case .input = c { mix = false }
        func s(_ offset: Int, _ part: UInt8, _ what: UInt8) -> Spot { Spot(offset: offset, code: [part, part, what], index: 0) }
        func band(_ n: Int, _ at: Int, _ what: UInt8) -> Spot {
            let part: UInt8 = mix ? 0x28 : 0x0F
            return Spot(offset: 136 + n * 6 + at, code: [part, part, what], index: UInt8(n))
        }
        switch self {
        case .hpf, .hpfFreq, .gate, .gateThreshold, .gateDepth, .gateAttack, .gateRelease, .gateHold: if mix { return nil }
        default: break
        }
        switch self {
        case .eq: return mix ? s(185, 0x28, 0x16) : s(185, 0x0F, 0x10)
        case .hpf: return s(103, 0x0C, 0x0C)
        case .hpfFreq: return s(100, 0x0C, 0x0D)
        case .gate: return s(133, 0x0D, 0x0C)
        case .gateThreshold: return s(110, 0x0D, 0x0E)
        case .gateDepth: return s(112, 0x0D, 0x0F)
        case .gateAttack: return s(104, 0x0D, 0x10)
        case .gateRelease: return s(106, 0x0D, 0x11)
        case .gateHold: return s(108, 0x0D, 0x12)
        case .comp: return s(226, 0x10, 0x0C)
        case .compThreshold: return s(192, 0x10, 0x0E)
        case .compRatio: return s(196, 0x10, 0x0F)
        case .compGain: return s(194, 0x10, 0x10)
        case .compAttack: return s(188, 0x10, 0x11)
        case .compRelease: return s(190, 0x10, 0x12)
        case .lfGain: return band(0, 0, 0x0C)
        case .lfFreq: return band(0, 2, 0x0D)
        case .lfWidth: return band(0, 4, 0x0E)
        case .lfShape: return band(0, 5, 0x0F)
        case .lmGain: return band(1, 0, 0x0C)
        case .lmFreq: return band(1, 2, 0x0D)
        case .lmWidth: return band(1, 4, 0x0E)
        case .hmGain: return band(2, 0, 0x0C)
        case .hmFreq: return band(2, 2, 0x0D)
        case .hmWidth: return band(2, 4, 0x0E)
        case .hfGain: return band(3, 0, 0x0C)
        case .hfFreq: return band(3, 2, 0x0D)
        case .hfWidth: return band(3, 4, 0x0E)
        case .hfShape: return band(3, 5, 0x0F)
        default: return nil
        }
    }

    /// Kind and name on both mixers; offset and code on the SQ.
    private var facts: (kind: Kind, offset: Int, code: [UInt8], name: String) {
        switch self {
        case .hpf: return (.toggle, 87, [0x08, 0x0E, 0x0C], "High-pass")
        case .gate: return (.toggle, 121, [0x08, 0x0F, 0x0C], "Gate")
        case .comp: return (.toggle, 302, [0x08, 0x13, 0x0C], "Compressor")
        case .eq: return (.toggle, 173, [0x38, 0x11, 0x1A], "EQ")
        case .hpfFreq: return (.frequency, 84, [0x08, 0x0E, 0x0D], "High-pass frequency")
        case .gateThreshold: return (.dB, 98, [0x08, 0x0F, 0x0E], "Gate threshold")
        case .compThreshold: return (.dB, 248, [0x38, 0x13, 0x0E], "Compressor threshold")
        case .lfGain: return (.dB, 124, [0x38, 0x11, 0x0C], "EQ LF gain")
        case .lfFreq: return (.frequency, 126, [0x38, 0x11, 0x0D], "EQ LF frequency")
        case .lmGain: return (.dB, 130, [0x38, 0x11, 0x10], "EQ LM gain")
        case .lmFreq: return (.frequency, 132, [0x38, 0x11, 0x11], "EQ LM frequency")
        case .hmGain: return (.dB, 136, [0x38, 0x11, 0x13], "EQ HM gain")
        case .hmFreq: return (.frequency, 138, [0x38, 0x11, 0x14], "EQ HM frequency")
        case .hfGain: return (.dB, 142, [0x38, 0x11, 0x16], "EQ HF gain")
        case .hfFreq: return (.frequency, 144, [0x38, 0x11, 0x17], "EQ HF frequency")
        // These are as MixPad sends them, with the second byte twice.
        case .hpfSlope: return (.slope, 86, [0x0E, 0x0E, 0x0E], "High-pass slope")
        case .gateDepth: return (.dB, 100, [0x0F, 0x0F, 0x0F], "Gate depth")
        case .gateAttack: return (.time, 92, [0x0F, 0x0F, 0x10], "Gate attack")
        case .gateHold: return (.time, 96, [0x0F, 0x0F, 0x12], "Gate hold")
        case .gateRelease: return (.time, 94, [0x0F, 0x0F, 0x11], "Gate release")
        case .compRatio: return (.ratio, 267, [0x13, 0x13, 0x0F], "Compressor ratio")
        case .compAttack: return (.time, 244, [0x13, 0x13, 0x11], "Compressor attack")
        case .compRelease: return (.time, 246, [0x13, 0x13, 0x12], "Compressor release")
        case .compGain: return (.dB, 250, [0x13, 0x13, 0x10], "Compressor make-up gain")
        case .lmWidth: return (.width, 134, [0x11, 0x11, 0x12], "EQ LM width")
        case .hmWidth: return (.width, 140, [0x11, 0x11, 0x15], "EQ HM width")
        case .lfWidth: return (.width, 128, [0x11, 0x11, 0x0E], "EQ LF width")
        case .hfWidth: return (.width, 146, [0x11, 0x11, 0x18], "EQ HF width")
        case .lfShape: return (.shape, 129, [0x11, 0x11, 0x0F], "EQ LF shape")
        case .hfShape: return (.shape, 147, [0x11, 0x11, 0x19], "EQ HF shape")
        case .geq: return (.toggle, 241, [0x12, 0x12, 0x0C], "Graphic EQ")
        default: return (.dB, 176 + 2 * (band ?? 0), [0x12, 0x12, 0x0E], "Graphic EQ \(label)")
        }
    }
    var kind: Kind { facts.kind }
    var name: String { facts.name }

    struct Spot: Equatable {
        /// In a channel's block of the snapshot.
        let offset: Int
        /// The three bytes after F7 in its message.
        let code: [UInt8]
        /// The byte after the place, for bands that share a code: the SQ's graphic EQ, and the CQ's EQ.
        let index: UInt8
    }
    /// Nil if that mixer doesn't have it, or nobody knows where.
    func spot(for c: Channel, on m: MixerModel) -> Spot? {
        switch m {
        case .sq: return Spot(offset: facts.offset, code: facts.code, index: UInt8(band ?? 0))
        case .cq: return onCQ(c)
        case .dmix: return nil
        }
    }
    var size: Int {
        switch kind {
        case .toggle, .slope, .ratio, .width, .shape: return 1
        case .dB, .frequency, .time: return 2
        }
    }

    /// What the mixer's own knob covers. From the gate depth on, the ends are the numbers MixPad sent.
    var range: ClosedRange<Int> {
        switch self {
        case .hpf, .gate, .comp, .eq, .geq: return 0...1
        case .hpfFreq: return Self.raw(hz: 20)...Self.raw(hz: 2000)
        case .gateThreshold: return Self.raw(dB: -72)...Self.raw(dB: 18)
        case .compThreshold: return Self.raw(dB: -46)...Self.raw(dB: 18)
        case .lfGain, .lmGain, .hmGain, .hfGain: return Self.raw(dB: -15)...Self.raw(dB: 15)
        case .lfFreq, .lmFreq, .hmFreq, .hfFreq: return Self.raw(hz: 20)...Self.raw(hz: 20000)
        case .hpfSlope: return 1...3
        case .gateDepth: return Self.raw(dB: 0)...Self.raw(dB: 60)
        case .gateAttack: return 10123...32633      // 50 us to 300 ms
        case .gateHold: return 23832...39912        // 10 ms to 5 s
        case .gateRelease: return 23832...35747     // 10 ms to 1 s
        case .compRatio: return 0...40
        case .compAttack: return 8801...32633       // 30 us to 300 ms
        case .compRelease: return 27996...37541     // 50 ms to 2 s
        case .compGain: return Self.raw(dB: 0)...Self.raw(dB: 18)
        case .lfWidth, .lmWidth, .hmWidth, .hfWidth: return 1...25
        case .lfShape: return 0...11
        case .hfShape: return 0...10
        default: return Self.raw(dB: -12)...Self.raw(dB: 12)        // a graphic EQ band
        }
    }

    /// The shapes MixPad offers, in its order. The numbers between aren't known to mean anything.
    private var shapes: [(value: Int, name: String)] { self == .lfShape ? [(0, "bell"), (6, "shelf"), (11, "HPF")] : [(0, "bell"), (7, "shelf"), (10, "LPF")] }
    /// The display's colour for an EQ band, as MixPad draws it: LF magenta, LM cyan, HM blue, HF red.
    var bandColour: Int? {
        switch self {
        case .lfGain, .lfFreq, .lfWidth, .lfShape: return 5
        case .lmGain, .lmFreq, .lmWidth: return 6
        case .hmGain, .hmFreq, .hmWidth: return 4
        case .hfGain, .hfFreq, .hfWidth, .hfShape: return 1
        default: return nil
        }
    }
    /// Only a bell has a width. The SQ ignores a new one while the band is a high-pass.
    func works(with set: [MixerControl: Int]) -> Bool {
        switch self {
        case .lfWidth: return set[.lfShape] == 0
        case .hfWidth: return set[.hfShape] == 0
        default: return true
        }
    }
    func allows(_ v: Int) -> Bool { kind == .shape ? shapes.contains { $0.value == v } : range.contains(v) }

    /// 256 per dB around 8000 hex; 4608 per octave from 4 Hz.
    static func raw(dB: Double) -> Int { Int((0x8000 + dB * 256).rounded()) }
    static func dB(_ raw: Int) -> Double { Double(raw - 0x8000) / 256 }
    static func raw(hz: Double) -> Int { Int((4608 * log2(hz / 4)).rounded()) }
    static func hz(_ raw: Int) -> Double { 4 * pow(2, Double(raw) / 4608) }

    /// About 5958 per factor of ten, from 1 microsecond. Fits all eight ends
    /// above to within one.
    static func microseconds(_ raw: Int) -> Double { pow(10, (Double(raw) - 1.1) / 5957.75) }
    static func raw(microseconds us: Double) -> Int { Int((5957.75 * log10(max(us, 1.0)) + 1.1).rounded()) }

    /// What ratio each step is. From other people's notes, not yet compared
    /// with a mixer's screen; steps they leave out are estimated in `ratio`.
    private static let ratios: [Int: Double] = [
        0: 1, 11: 1.5, 12: 1.6, 13: 1.7, 14: 1.8, 17: 2.3, 18: 2.5, 19: 2.7, 20: 3, 22: 3.5, 24: 4, 26: 4.5, 27: 4.7,
        29: 5.3, 30: 5.5, 32: 6, 33: 7, 35: 10, 36: 12, 38: 20, 39: 40,
    ]
    private static func ratio(_ step: Int) -> (value: Double, estimated: Bool) {
        if let r = ratios[step] { return (r, false) }
        guard let a = ratios.keys.filter({ $0 < step }).max(), let b = ratios.keys.filter({ $0 > step }).min(),
              let low = ratios[a], let high = ratios[b] else { return (1, true) }
        return (low + (high - low) * Double(step - a) / Double(b - a), true)
    }
    static func ratioValue(forStep step: Int) -> Double {
        if step >= 40 { return 20 }
        return min(max(ratio(step).value, 1), 20)
    }
    static func ratioStep(forValue value: Double) -> Int {
        let clamped = min(max(value, 1), 20)
        return (0...38).min(by: { abs(ratio($0).value - clamped) < abs(ratio($1).value - clamped) }) ?? 0
    }

    /// EQ width in octaves, from step 1. Steps 1, 16 and 25 were read off
    /// MixPad's screen; the others are the round numbers that fit between.
    private static let widths = ["1.5", "1.4", "1.3", "1.2", "1.1", "1", "0.95", "0.9", "0.85", "0.8", "0.75", "0.7", "0.65", "0.6", "0.55", "0.5",
                                 "0.45", "0.4", "1/3", "1/4", "1/5", "1/6", "1/7", "1/8", "1/9"]

    /// Half a dB (a whole one on the graphic EQ), a semitone, a tenth longer or the next step per click.
    func turned(_ v: Int, by clicks: Int) -> Int {
        let new: Int
        switch kind {
        case .toggle: return v
        case .dB:
            let step = band == nil ? 128 : 256
            new = Int((Double(v + clicks * step) / Double(step)).rounded()) * step
        case .frequency: new = v + clicks * 384
        case .time: new = v + clicks * 248
        case .slope, .ratio, .width: new = v + clicks
        case .shape:
            guard let at = shapes.firstIndex(where: { $0.value == v }) else { return v }
            return shapes[min(max(at + clicks, 0), shapes.count - 1)].value
        }
        return min(max(new, range.lowerBound), range.upperBound)
    }

    /// 0...1 along its range.
    func fraction(_ v: Int) -> Double {
        let r = range
        return min(max(Double(v - r.lowerBound) / Double(r.upperBound - r.lowerBound), 0), 1)
    }

    /// At most 5 characters, or 3 for a switch.
    func text(_ v: Int) -> String {
        func short(_ x: Double) -> String { let s = String(format: "%.1f", x); return s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
        switch kind {
        case .toggle: return v == 1 ? "on" : "off"
        case .dB:
            // Three digits and a sign, so a graphic EQ band's name fits beside it.
            let d = Self.dB(v), s = band != nil && abs(d) >= 9.95 ? "\(Int(d.rounded()))" : short(d), gain = range.upperBound - 0x8000 == 0x8000 - range.lowerBound
            return s == "-0" ? "0" : gain && Self.dB(v) >= 0.05 ? "+" + s : s
        case .frequency:
            let f = Self.hz(v)
            return f < 999.5 ? "\(Int(f.rounded()))" : short(f / 1000) + "k"
        case .time:
            let t = Self.microseconds(v)
            if t < 999.5 { return "\(Int(t.rounded()))us" }
            if t < 9950 { return short(t / 1000) + "ms" }
            return t < 999_500 ? "\(Int((t / 1000).rounded()))ms" : short(t / 1_000_000) + "s"
        case .slope: return "\(6 + v * 6)"
        case .ratio:
            if v == range.upperBound { return "inf" }
            let (r, estimated) = Self.ratio(v)
            return estimated ? "~" + (r < 1.5 ? String(format: "%.2f", r) : short(r)) : short(r)
        case .width:
            guard Self.widths.indices.contains(v - 1) else { return "?" }
            return ([1, 6, 16, 25].contains(v) ? "" : "~") + Self.widths[v - 1]
        case .shape: return shapes.first { $0.value == v }?.name ?? "?"
        }
    }
    /// For sentences.
    func words(_ v: Int) -> String {
        switch kind {
        case .toggle: return v == 1 ? "ON" : "OFF"
        case .dB: return text(v) + " dB"
        case .frequency: return text(v) + (text(v).hasSuffix("k") ? "Hz" : " Hz")
        case .time: return text(v)
        case .slope: return text(v) + " dB/octave"
        case .ratio: return text(v) + ":1"
        case .width: return text(v) + " octave"
        case .shape: return text(v)
        }
    }
}
