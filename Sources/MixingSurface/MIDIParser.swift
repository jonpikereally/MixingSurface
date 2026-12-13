import Foundation

/// Splits a MIDI byte stream into messages. Handles running status, real-time
/// bytes in the middle of other messages, and SysEx spread over several reads.
struct MIDIParser {
    private var status: UInt8 = 0
    private var data: [UInt8] = []
    private var sysex: [UInt8]?
    static let longestSysex = 4096

    mutating func reset() { self = MIDIParser() }

    mutating func feed<S: Sequence>(_ bytes: S, _ emit: ([UInt8]) -> Void) where S.Element == UInt8 {
        for b in bytes {
            if b >= 0xF8 { continue }                       // clock, active sensing…
            if b == 0xF0 { sysex = [b]; status = 0; data = []; continue }
            if b == 0xF7 {
                if var s = sysex { s.append(b); emit(s) }
                sysex = nil; continue
            }
            if b >= 0x80 {
                sysex = nil
                data = []
                status = b >= 0xF0 ? 0 : b                  // system common messages aren't used here
                continue
            }
            if sysex != nil {
                sysex?.append(b)
                if (sysex?.count ?? 0) > Self.longestSysex { sysex = nil }
                continue
            }
            guard status != 0 else { continue }
            data.append(b)
            let kind = status & 0xF0
            if data.count == (kind == 0xC0 || kind == 0xD0 ? 1 : 2) {
                emit([status] + data)
                data = []                                   // running status: keep `status`
            }
        }
    }
}

/// NRPN messages to and from the mixer.
enum NRPN {
    static func select(_ p: Param, _ ch: Int) -> [UInt8] {
        let s = 0xB0 | UInt8((ch - 1) & 0x0F)
        return [s, 0x63, p.msb, s, 0x62, p.lsb]
    }
    static func set(_ p: Param, _ value: Int, channel ch: Int) -> [UInt8] {
        let s = 0xB0 | UInt8((ch - 1) & 0x0F), v = min(max(value, 0), 0x3FFF)
        return select(p, ch) + [s, 0x06, UInt8(v >> 7), s, 0x26, UInt8(v & 0x7F)]
    }
    static func get(_ p: Param, channel ch: Int) -> [UInt8] {
        select(p, ch) + [0xB0 | UInt8((ch - 1) & 0x0F), 0x60, 0x7F]
    }
    /// SoftKey n (1-16) is note 30 hex + n - 1.
    static func softKey(_ n: Int, down: Bool, channel ch: Int) -> [UInt8] {
        let c = UInt8((ch - 1) & 0x0F), note = UInt8(0x30 + min(max(n, 1), 16) - 1)
        return down ? [0x90 | c, note, 0x7F] : [0x80 | c, note, 0x00]
    }
}

/// Puts the mixer's four-part NRPN messages back together.
struct NRPNReader {
    private var msb: UInt8?, lsb: UInt8?, coarse: UInt8?
    let status: UInt8
    init(channel: Int) { status = 0xB0 | UInt8((channel - 1) & 0x0F) }

    mutating func read(_ m: [UInt8]) -> (Param, Int)? {
        guard m.count == 3, m[0] == status else { return nil }
        switch m[1] {
        case 0x63: msb = m[2]; lsb = nil; coarse = nil
        case 0x62: lsb = m[2]; coarse = nil
        case 0x06: coarse = m[2]
        case 0x26:
            guard let msb, let lsb, let c = coarse else { return nil }
            coarse = nil
            return (Param(Int(msb), Int(lsb)), Int(c) << 7 | Int(m[2]))
        default: break
        }
        return nil
    }
}
