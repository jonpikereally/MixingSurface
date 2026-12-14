import Foundation

/// The mixer's "NRPN Fader Law" setting (on the SQ, Utility → General → MIDI).
enum FaderLaw: String, Codable { case linear, audio }

/// Conversions between the mixers' 14-bit level numbers, dB, and fader position.
/// Fader position is a 14-bit number using the SQ's own audio taper, so 0 dB
/// sits at about 77% of the travel, as it does on an SQ fader.
enum Levels {
    static let minusInfinity = -200.0

    /// (dB, value) from the document's "Example Linear Taper Level Values".
    static let linear: [(db: Double, raw: Int)] = table("""
        -89 24 16|-85 27 71|-80 2C 42|-75 31 14|-70 35 65|-65 3A 37|-60 3F 09|-55 43 5A|-50 48 2C|-45 4C 7D|\
        -40 51 4F|-38 53 3C|-36 55 2A|-35 56 21|-34 57 17|-33 58 0E|-32 59 05|-31 59 7C|-30 5A 72|-29 5B 69|\
        -28 5C 60|-27 5D 56|-26 5E 4D|-25 5F 44|-24 60 3B|-23 61 31|-22 62 28|-21 63 1F|-20 64 16|-19 65 0C|\
        -18 66 03|-17 66 7A|-16 67 70|-15 68 67|-14 69 5E|-13 6A 55|-12 6B 4B|-11 6C 42|-10 6D 39|-9 6E 2F|\
        -8 6F 26|-7 70 1D|-6 71 14|-5 72 0A|-4 73 01|-3 73 78|-2 74 6F|-1 75 65|0 76 5C|1 77 53|2 78 49|\
        3 79 40|4 7A 37|5 7B 2E|6 7C 24|7 7D 1B|8 7E 12|9 7F 08|10 7F 7F
        """)

    /// (dB, value) from the document's "Approximate Audio Taper Level Values",
    /// which the CQ document repeats as its only level table.
    static let audio: [(db: Double, raw: Int)] = table("""
        -89 01 40|-85 02 00|-80 02 40|-75 03 40|-70 04 00|-65 05 00|-60 06 00|-55 07 00|-50 08 00|-45 0C 00|\
        -40 0F 40|-38 12 40|-36 15 40|-35 17 00|-34 19 00|-33 1A 40|-32 1C 00|-31 1D 40|-30 1F 00|-29 20 40|\
        -28 22 00|-27 23 40|-26 25 00|-25 26 40|-24 28 40|-23 2A 00|-22 2B 40|-21 2D 00|-20 2E 40|-19 30 00|\
        -18 31 40|-17 33 00|-16 34 40|-15 36 00|-14 38 00|-13 39 40|-12 3B 00|-11 3C 40|-10 3E 00|-9 41 40|\
        -8 44 40|-7 48 00|-6 4B 00|-5 4E 40|-4 52 40|-3 56 40|-2 5A 00|-1 5E 00|0 62 00|1 65 40|2 69 00|\
        3 6C 40|4 70 00|5 73 40|6 75 40|7 78 00|8 7A 40|9 7D 00|10 7F 40
        """)

    private static func table(_ s: String) -> [(db: Double, raw: Int)] {
        s.split(separator: "|").compactMap { row in
            let p = row.split(separator: " ")
            guard p.count == 3, let db = Double(p[0]), let c = Int(p[1], radix: 16), let f = Int(p[2], radix: 16) else { return nil }
            return (db, c << 7 | f)
        }
    }

    private static func table(_ law: FaderLaw) -> [(db: Double, raw: Int)] { law == .linear ? linear : audio }

    static func db(raw: Int, law: FaderLaw) -> Double {
        let t = table(law)
        guard let first = t.first, let last = t.last, raw >= first.raw else {
            return raw <= 0 ? minusInfinity : (raw * 2 < (t.first?.raw ?? 0) ? minusInfinity : t.first?.db ?? minusInfinity)
        }
        if raw >= last.raw { return last.db }
        for i in 1..<t.count where raw <= t[i].raw {
            let a = t[i - 1], b = t[i]
            return a.db + (b.db - a.db) * Double(raw - a.raw) / Double(b.raw - a.raw)
        }
        return first.db
    }

    static func raw(db: Double, law: FaderLaw) -> Int {
        let t = table(law)
        guard let first = t.first, let last = t.last else { return 0 }
        if db < first.db { return 0 }
        if db >= last.db { return last.raw }
        var value = first.raw
        for i in 1..<t.count where db <= t[i].db {
            let a = t[i - 1], b = t[i]
            value = Int((Double(a.raw) + Double(b.raw - a.raw) * (db - a.db) / (b.db - a.db)).rounded())
            break
        }
        // Audio taper only has half steps of the coarse byte.
        return law == .audio ? Int((Double(value) / 64).rounded()) * 64 : value
    }

    static func position(raw: Int, law: FaderLaw) -> Int {
        if law == .audio { return min(max(raw, 0), 0x3FFF) }
        let d = db(raw: raw, law: law)
        return d <= minusInfinity ? 0 : audioValue(db: d)
    }

    static func raw(position: Int, law: FaderLaw) -> Int {
        let p = min(max(position, 0), 0x3FFF)
        if p < 96 { return 0 }                              // the bottom of the travel is off
        if law == .audio { return min(Int((Double(p) / 64).rounded()) * 64, audio.last?.raw ?? 0) }
        return raw(db: db(raw: p, law: .audio), law: .linear)
    }

    /// Audio-taper value without the half-step rounding, for motor positions.
    private static func audioValue(db: Double) -> Int {
        guard let first = audio.first, let last = audio.last else { return 0 }
        if db < first.db { return 0 }
        if db >= last.db { return last.raw }
        for i in 1..<audio.count where db <= audio[i].db {
            let a = audio[i - 1], b = audio[i]
            return Int((Double(a.raw) + Double(b.raw - a.raw) * (db - a.db) / (b.db - a.db)).rounded())
        }
        return first.raw
    }

    static func text(db: Double) -> String {
        if db <= minusInfinity { return "-inf" }
        if abs(db) < 0.05 { return "0.0" }
        return String(format: db > 0 ? "+%.1f" : "%.1f", db)
    }

    /// Works the mixer's law out from level numbers it sent. Audio taper only
    /// uses fine bytes 00 and 40; nearly every linear value uses others.
    /// Nil means there isn't enough to go on.
    static func detect(_ received: [Int]) -> FaderLaw? {
        let used = Set(received.filter { $0 > 0 })
        if used.contains(where: { $0 & 0x3F != 0 }) { return .linear }
        return used.count >= 2 ? .audio : nil
    }
}

/// Pan is 14-bit. The centre is `MixerModel.panCentre`.
enum Pan {
    static let full = 0x3FFF

    static func text(_ raw: Int, centre: Int) -> String {
        let pct = Int((Double(raw - centre) / Double(centre) * 100).rounded())
        return pct == 0 ? "CTR" : pct < 0 ? "L\(min(-pct, 100))" : "R\(min(pct, 100))"
    }

    /// One knob click is 1%; a turn that crosses the centre stops there.
    static func turned(_ raw: Int, by clicks: Int, centre: Int) -> Int {
        let next = raw + clicks * 82
        if (raw < centre && next > centre) || (raw > centre && next < centre) || abs(next - centre) < 41 { return centre }
        return min(max(next, 0), full)
    }
}
