import Foundation

/// One NRPN parameter: MSB << 7 | LSB. These are the SQ's; `MixerModel` says
/// which of them a CQ has and where it differs.
/// Every number here comes from Allen & Heath's "SQ MIDI Protocol" Issue 5
/// (firmware 1.5.0 or later), section 4. The tables there are regular, so
/// they're written as formulas; Tests/main.swift checks them against rows
/// copied from the document.
struct Param: Hashable, Comparable {
    let number: Int
    init(_ msb: Int, _ lsb: Int) { number = msb << 7 | lsb }
    init(number: Int) { self.number = number }
    var msb: UInt8 { UInt8((number >> 7) & 0x7F) }
    var lsb: UInt8 { UInt8(number & 0x7F) }
    func offset(_ n: Int) -> Param { Param(number: number + n) }
    static func < (a: Param, b: Param) -> Bool { a.number < b.number }
}

/// Where sends go when the faders are in "sends on faders" mode.
enum Bus: Hashable {
    case aux(Int)       // 1...12
    case fx(Int)        // 1...4

    var id: String {
        switch self { case .aux(let n): return "aux\(n)"; case .fx(let n): return "fxs\(n)" }
    }
    /// The bus's own output, which the LR strip controls in sends mode.
    var master: Channel {
        switch self { case .aux(let n): return .aux(n); case .fx(let n): return .fxSend(n) }
    }
}

/// Anything a strip can control.
enum Channel: Hashable {
    case input(Int)     // 1...48
    case group(Int)     // 1...12
    case fxReturn(Int)  // 1...8
    case lr
    case aux(Int)       // 1...12
    case fxSend(Int)    // 1...4
    case matrix(Int)    // 1...3
    case dca(Int)       // 1...8
    // Only on the CQ, which numbers them like the SQ's inputs 25, 27, 29 and 31.
    case stereo(Int)    // 1...2
    case usb
    case bluetooth

    var id: String {
        switch self {
        case .input(let n): return "ip\(n)"
        case .group(let n): return "grp\(n)"
        case .fxReturn(let n): return "fxr\(n)"
        case .lr: return "lr"
        case .aux(let n): return "aux\(n)"
        case .fxSend(let n): return "fxs\(n)"
        case .matrix(let n): return "mtx\(n)"
        case .dca(let n): return "dca\(n)"
        case .stereo(let n): return "st\(n)"
        case .usb: return "usb"
        case .bluetooth: return "bt"
        }
    }

    /// What the strip says until you name it. 7 characters at most.
    var defaultName: String {
        switch self {
        case .input(let n): return "Ip \(n)"
        case .group(let n): return "Grp \(n)"
        case .fxReturn(let n): return "FXRt \(n)"
        case .lr: return "LR"
        case .aux(let n): return "Aux \(n)"
        case .fxSend(let n): return "FXSd \(n)"
        case .matrix(let n): return "Mtx \(n)"
        case .dca(let n): return "DCA \(n)"
        case .stereo(let n): return "ST \(n)"
        case .usb: return "USB"
        case .bluetooth: return "BT"
        }
    }

    /// Row in the document's source order (Ip1-48, Grp1-12, FX1-8Rtn), for
    /// everything that can be sent to LR.
    private var sourceRow: Int? {
        switch self {
        case .input(let n): return n - 1
        case .group(let n): return 48 + n - 1
        case .fxReturn(let n): return 60 + n - 1
        case .stereo(let n): return 24 + (n - 1) * 2
        case .usb: return 28
        case .bluetooth: return 30
        default: return nil
        }
    }

    var isSource: Bool { sourceRow != nil }

    /// Row in the document's output order (LR, Aux1-12, FX1-4Snd, Mtx1-3).
    private var outputRow: Int? {
        switch self {
        case .lr: return 0
        case .aux(let n): return n
        case .fxSend(let n): return 13 + n - 1
        case .matrix(let n): return 17 + n - 1
        default: return nil
        }
    }

    var mute: Param {
        switch self {
        case .input, .group, .fxReturn, .stereo, .usb, .bluetooth: return Param(0x00, sourceRow ?? 0)
        case .lr, .aux, .fxSend: return Param(0x00, 0x44 + (outputRow ?? 0))
        case .matrix(let n): return Param(0x00, 0x55 + n - 1)
        case .dca(let n): return Param(0x02, n - 1)
        }
    }

    /// The main fader: source to LR, an output's own level, or the DCA.
    var level: Param {
        if let r = sourceRow { return Param(0x40, r) }
        if let r = outputRow { return Param(0x4F, r) }
        if case .dca(let n) = self { return Param(0x4F, 0x20 + n - 1) }
        return Param(0x4F, 0)
    }

    /// This source's send to a bus, or nil where the SQ has none.
    func send(to bus: Bus) -> Param? {
        guard let r = sourceRow else { return nil }
        switch bus {
        case .aux(let a):
            // The document lists Grp1 to Aux1-11, Grp2 to Aux1-10 … Grp11 to Aux1, Grp12 to none.
            if case .group(let g) = self, a + g > 12 { return nil }
            return Param(0x40, 0x44).offset(r * 12 + a - 1)
        case .fx(let f):
            return Param(0x4C, 0x14).offset(r * 4 + f - 1)
        }
    }

    /// Pan (or balance) to LR, or an output's own balance. Pan numbers are the
    /// level numbers with 10 (hex) added to the MSB. FX sends and DCAs have none.
    var pan: Param? {
        switch self {
        case .dca, .fxSend: return nil
        default: return level.offset(0x10 << 7)
        }
    }

    func pan(to bus: Bus) -> Param? {
        guard case .aux = bus else { return nil }       // FX sends have no pan
        return send(to: bus)?.offset(0x10 << 7)
    }
}
