import Foundation

/// One line in the Live Monitor: decoded into plain words, with its raw bytes
/// beside it for inspecting on click. Main-thread only, like `Controller`.
struct ActivityEvent: Encodable, Equatable {
    enum Direction: String, Encodable, CaseIterable {
        case tx, rx, sys
        var label: String {
            switch self {
            case .tx: return "TX"
            case .rx: return "RX"
            case .sys: return "•"
            }
        }
    }
    enum Source: String, Encodable, CaseIterable {
        case extender, mixer, native, bridge
        var title: String {
            switch self {
            case .extender: return "Extender"
            case .mixer: return "Mixer"
            case .native: return "Native"
            case .bridge: return "Bridge"
            }
        }
    }
    enum Kind: String, Encodable {
        case fader, mute, pan, button, control, scene, status, poll, raw
    }

    let id: Int
    let time: String
    let direction: Direction
    let source: Source
    let kind: Kind
    /// Low-level traffic (polls, unchanged replies, surface redraws, raw MCU frames)
    /// hidden in Simple view and shown in Advanced view.
    let advanced: Bool
    let text: String
    let raw: String

    /// One plain-text line, for copying out of the monitor.
    var line: String {
        let base = "\(time)  \(direction.label.padding(toLength: 2, withPad: " ", startingAt: 0))  \(source.title.padding(toLength: 8, withPad: " ", startingAt: 0))  \(text)"
        return raw.isEmpty ? base : "\(base)  [\(raw)]"
    }
}

/// Keeps the newest decoded events for the Live Monitor on both Mac and Raspberry Pi.
/// Simple and Advanced events have separate ring buffers so periodic polling never
/// pushes real fader, mute, button or status events out of the history.
final class ActivityLog {
    static let maxSimple = 300
    static let maxDetail = 400

    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var clock: () -> Date = { Date() }
    var onEvent: ((ActivityEvent) -> Void)?
    var onClear: (() -> Void)?

    private var simple: [ActivityEvent] = []
    private var detail: [ActivityEvent] = []
    private var nextID = 1
    private var stamps: [TimeInterval] = []
    private(set) var lastTraffic: TimeInterval?

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    @discardableResult
    func record(_ direction: ActivityEvent.Direction, _ source: ActivityEvent.Source, _ kind: ActivityEvent.Kind,
                _ text: String, bytes: [UInt8] = [], advanced: Bool = false) -> ActivityEvent {
        let t = now()
        if direction != .sys {
            lastTraffic = t
            stamps.append(t)
            prune(at: t)
        }
        let e = ActivityEvent(id: nextID, time: Self.formatter.string(from: clock()),
                              direction: direction, source: source, kind: kind,
                              advanced: advanced, text: text, raw: Self.hex(bytes))
        nextID += 1
        if advanced {
            detail.append(e)
            if detail.count > Self.maxDetail { detail.removeFirst(detail.count - Self.maxDetail) }
        } else {
            simple.append(e)
            if simple.count > Self.maxSimple { simple.removeFirst(simple.count - Self.maxSimple) }
        }
        onEvent?(e)
        return e
    }

    /// Events in chronological order. `after` returns only newer events.
    func events(advanced: Bool, after: Int = 0) -> [ActivityEvent] {
        guard advanced else { return after == 0 ? simple : simple.filter { $0.id > after } }
        var out: [ActivityEvent] = []
        out.reserveCapacity(simple.count + detail.count)
        var i = 0, j = 0
        while i < simple.count || j < detail.count {
            let pickSimple: Bool
            if i >= simple.count { pickSimple = false }
            else if j >= detail.count { pickSimple = true }
            else { pickSimple = simple[i].id < detail[j].id }
            let e = pickSimple ? simple[i] : detail[j]
            if pickSimple { i += 1 } else { j += 1 }
            if e.id > after { out.append(e) }
        }
        return out
    }

    var latestSimple: ActivityEvent? { simple.last }
    var totalCount: Int { nextID - 1 }

    /// Messages per second over the last second.
    func rate(at time: TimeInterval? = nil) -> Int {
        prune(at: time ?? now())
        return stamps.count
    }

    /// Plain words for how recently traffic moved ("active now", "4 s ago", or nil).
    func lastActivityText(at time: TimeInterval? = nil) -> String? {
        guard let last = lastTraffic else { return nil }
        let age = max(0, Int((time ?? now()) - last))
        if age <= 2 { return "active now" }
        if age < 60 { return "\(age) s ago" }
        return "\(age / 60) m ago"
    }

    func clear() {
        simple = []
        detail = []
        onClear?()
    }

    private func prune(at t: TimeInterval) {
        let cutoff = t - 1.0
        if let first = stamps.firstIndex(where: { $0 >= cutoff }) {
            if first > 0 { stamps.removeFirst(first) }
        } else if !stamps.isEmpty {
            stamps = []
        }
    }

    static func hex(_ bytes: [UInt8], limit: Int = 32) -> String {
        guard !bytes.isEmpty else { return "" }
        let shown = bytes.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
        return bytes.count > limit ? "\(shown) … (\(bytes.count) B)" : shown
    }
}

/// Turns an NRPN parameter number back into the channel and control it belongs to,
/// so the Live Monitor can show plain words instead of hex numbers.
enum ParamLookup {
    enum Meaning: Equatable {
        case level(Channel, Bus?)
        case mute(Channel)
        case pan(Channel, Bus?)
    }

    private static let sqMap = build(.sq)
    private static let cqMap = build(.cq)

    private static func build(_ m: MixerModel) -> [Param: Meaning] {
        var map: [Param: Meaning] = [:]
        for c in m.channels {
            let mute = m.mute(c)
            if map[mute] == nil { map[mute] = .mute(c) }
            if let p = m.level(c), map[p] == nil { map[p] = .level(c, nil) }
            if let p = m.pan(c), map[p] == nil { map[p] = .pan(c, nil) }
            for b in m.buses {
                if let p = m.level(c, to: b), map[p] == nil { map[p] = .level(c, b) }
                if let p = m.pan(c, to: b), map[p] == nil { map[p] = .pan(c, b) }
            }
        }
        return map
    }

    static func find(_ p: Param, on m: MixerModel) -> Meaning? {
        switch m {
        case .sq: return sqMap[p]
        case .cq: return cqMap[p]
        case .dmix: return DMixMap.meaning(for: p)
        }
    }

    static func label(_ c: Channel, on m: MixerModel, name: (Channel) -> String) -> String {
        let def = m.defaultName(c), shown = name(c)
        return shown.isEmpty || shown == def ? def : "\(def) (\(shown))"
    }

    static func describe(_ p: Param, value: Int?, on m: MixerModel, law: FaderLaw,
                         name: (Channel) -> String) -> (kind: ActivityEvent.Kind, text: String) {
        func db(_ raw: Int) -> String {
            let d = m == .dmix ? DMixFader.db(raw: raw) : Levels.db(raw: raw, law: law)
            let t = Levels.text(db: d)
            return t == "-inf" ? "-inf" : "\(t) dB"
        }
        switch find(p, on: m) {
        case .level(let c, nil):
            let who = label(c, on: m, name: name)
            return (.fader, value.map { "\(who) fader → \(db($0))" } ?? "\(who) fader")
        case .level(let c, let b?):
            let who = label(c, on: m, name: name), bus = name(b.master)
            return (.fader, value.map { "\(who) → \(bus) send → \(db($0))" } ?? "\(who) → \(bus) send")
        case .mute(let c):
            let who = label(c, on: m, name: name)
            return (.mute, value.map { "\(who) mute \($0 != 0 ? "ON" : "OFF")" } ?? "\(who) mute")
        case .pan(let c, nil):
            let who = label(c, on: m, name: name)
            return (.pan, value.map { "\(who) pan → \(Pan.text($0, centre: m.panCentre))" } ?? "\(who) pan")
        case .pan(let c, let b?):
            let who = label(c, on: m, name: name), bus = name(b.master)
            return (.pan, value.map { "\(who) → \(bus) pan → \(Pan.text($0, centre: m.panCentre))" } ?? "\(who) → \(bus) pan")
        case nil:
            let code = m == .dmix ? (DMixMap.vskpKey(for: p) ?? String(format: "DMix %X", p.number)) : String(format: "NRPN %02X %02X", p.msb, p.lsb)
            return (.raw, value.map { "\(code) = \($0)" } ?? code)
        }
    }

    static func describeSurface(_ e: SurfaceEvent, stripName: String?, touched: Bool) -> (kind: ActivityEvent.Kind, text: String) {
        func strip(_ i: Int) -> String {
            if let s = stripName, !s.isEmpty { return "Strip \(i + 1) (\(s))" }
            return "Strip \(i + 1)"
        }
        switch e {
        case .touch(let i, let down): return (.button, "\(strip(i)) touch \(down ? "DOWN" : "UP")")
        case .fader(let i, let pos): return (.fader, "\(strip(i)) fader = \(pos)\(touched ? "" : " (no touch)")")
        case .masterTouch(let down): return (.button, "Master touch \(down ? "DOWN" : "UP")")
        case .masterFader(let pos): return (.fader, "Master fader = \(pos)\(touched ? "" : " (no touch)")")
        case .bank(let dir): return (.button, dir < 0 ? "Bank Left" : "Bank Right")
        case .channelStep(let dir): return (.button, dir < 0 ? "Channel Left" : "Channel Right")
        case .knob(let i, let clicks): return (.pan, "\(strip(i)) knob \(clicks > 0 ? "+\(clicks)" : "\(clicks)")")
        case .knobPress(let i, let down): return (.button, "\(strip(i)) knob \(down ? "press" : "release")")
        case .rec(let i, let down): return (.button, "\(strip(i)) REC \(down ? "press" : "release")")
        case .solo(let i, let down): return (.button, "\(strip(i)) SOLO \(down ? "press" : "release")")
        case .mute(let i, let down): return (.button, "\(strip(i)) MUTE \(down ? "press" : "release")")
        case .select(let i, let down): return (.button, "\(strip(i)) SELECT \(down ? "press" : "release")")
        }
    }

    static func describeSurfaceOut(key: String, bytes: [UInt8]) -> String {
        if key == "touchless" { return "Touchless faders \(bytes.count >= 7 && bytes[6] == 1 ? "ON" : "OFF")" }
        if key == "colour" { return "Scribble strip colours" }
        if key == "fm" {
            let pos = bytes.count == 3 ? Int(bytes[2]) << 7 | Int(bytes[1]) : 0
            return "Master motor → \(pos)"
        }
        if key == "as0" || key == "as1" { return "Assignment display" }
        if let first = key.first, let n = Int(key.dropFirst()) {
            switch first {
            case "f":
                let pos = bytes.count == 3 ? Int(bytes[2]) << 7 | Int(bytes[1]) : 0
                return "Strip \(n + 1) motor → \(pos)"
            case "t": return "Strip \(n + 1) top display"
            case "b": return "Strip \(n + 1) bottom display"
            case "r": return "Strip \(n + 1) REC LED \(bytes.last == 0x7F ? "ON" : "OFF")"
            case "s": return "Strip \(n + 1) SOLO LED \(bytes.last == 0x7F ? "ON" : "OFF")"
            case "m": return "Strip \(n + 1) MUTE LED \(bytes.last == 0x7F ? "ON" : "OFF")"
            case "e": return "Strip \(n + 1) SELECT LED \(bytes.last == 0x7F ? "ON" : "OFF")"
            case "k": return "Strip \(n + 1) knob ring"
            default: break
            }
        }
        return "Extender update (\(key))"
    }
}
