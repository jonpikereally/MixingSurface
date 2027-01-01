import Foundation
#if os(macOS)
let computer = "Mac"
#else
let computer = "Raspberry Pi"          // build-pi.sh --tests: the same tests, run on one
#endif

// Test runner: ./test.sh. Offline checks first, then a real TCP conversation
// with Tests/fake_mixer.py when a port is given.

// Never the app's real settings and layouts, even when run without test.sh.
if ProcessInfo.processInfo.environment["MS_FOLDER"] == nil { setenv("MS_FOLDER", NSTemporaryDirectory() + "ms-tests-data", 1) }
if Platform.data.path.contains("Application Support") { print("FAIL: the tests would use the app's own files"); exit(1) }

var passed = 0, failures = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failures += 1; print("FAIL: \(what)") } }
func same<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what): got \(a), expected \(b)") }
func hex(_ s: String) -> [UInt8] { s.split(separator: " ").compactMap { UInt8($0, radix: 16) } }
func P(_ s: String) -> Param { let b = hex(s); return Param(Int(b[0]), Int(b[1])) }
func bytes(_ s: MixerControl, _ m: MixerModel, _ place: UInt8, _ v: Int) -> [UInt8] { m.channel(at: Int(place)).flatMap { s.spot(for: $0, on: m) }.map { NativeRequest.set($0, place: place, v).bytes } ?? [] }

if CommandLine.arguments.contains("--dump") {
    // Every parameter the app can use, for comparing with the document.
    func p(_ kind: String, _ c: String, _ d: String, _ x: Param?) {
        if let x { print(kind, c, d, String(format: "%02X %02X", x.msb, x.lsb)) }
    }
    let m: MixerModel = CommandLine.arguments.contains("cq") ? .cq : .sq
    for c in m.channels {
        p("mute", c.id, "-", m.mute(c)); p("level", c.id, "main", m.level(c)); p("pan", c.id, "main", m.pan(c))
        for b in m.buses { p("level", c.id, b.id, m.level(c, to: b)); p("pan", c.id, b.id, m.pan(c, to: b)) }
    }
    exit(0)
}

// MARK: Examples printed in the document
same(NRPN.set(Channel.input(1).level, Levels.raw(db: 0, law: .linear), channel: 1), hex("B0 63 40 B0 62 00 B0 06 76 B0 26 5C"), "Ip1 to LR 0dB linear")
// The document's linear examples for -12, -20 and -24 dB are 0.6 to 0.9 dB away
// from its own table; the 0 dB ones agree. The app follows the table.
same(NRPN.set(Channel.input(40).send(to: .aux(5))!, Levels.raw(db: 0, law: .linear), channel: 4), hex("B3 63 44 B3 62 1C B3 06 76 B3 26 5C"), "Ip40 to Aux5 0dB, Ch4")
same(NRPN.set(Channel.input(36).send(to: .fx(3))!, Levels.raw(db: -12, law: .audio), channel: 14), hex("BD 63 4D BD 62 22 BD 06 3B BD 26 00"), "Ip36 to FX3 audio")
same(NRPN.set(Channel.group(4).send(to: .aux(8))!, Levels.raw(db: -24, law: .audio), channel: 4), hex("B3 63 45 B3 62 2F B3 06 28 B3 26 40"), "Grp4 to Aux8 audio")
same(NRPN.set(Channel.lr.mute, 0, channel: 1), hex("B0 63 00 B0 62 44 B0 06 00 B0 26 00"), "LR mute off")
same(NRPN.get(Channel.input(1).level, channel: 1), hex("B0 63 40 B0 62 00 B0 60 7F"), "get Ip1 to LR")
same(NRPN.softKey(7, down: true, channel: 5), hex("94 36 7F"), "SoftKey 7 down")
same(NRPN.softKey(1, down: false, channel: 1), hex("80 30 00"), "SoftKey 1 up")
same(Channel.input(24).pan(to: .aux(5))!, P("52 5C"), "Ip24 pan to Aux5")
same(Channel.group(3).pan(to: .aux(2))!, P("55 1D"), "Grp3 balance to Aux2")
check(Channel.group(12).send(to: .aux(1)) == nil && Channel.group(11).send(to: .aux(1)) != nil, "groups only feed the auxes the SQ allows")
for m in MixerModel.allCases {
    check(Set(m.channels.map(\.id)).count == m.channels.count && m.channels.allSatisfy { m.channel($0.id) == $0 }, "\(m) channel ids")
    check(m.channels.allSatisfy { m.defaultName($0).count <= 7 }, "\(m) names fit the display")
    let l = Layout.standard(m)
    same(l.repaired(for: m), l, "\(m) standard layout only uses channels it has")
    check(l.layers.allSatisfy { $0.strips.last == "lr" }, "\(m) LR on strip 8")
}

// MARK: CQ, against every number in its document
do {
    let text = (try? String(contentsOfFile: "Tests/cq_params.txt", encoding: .utf8)) ?? ""
    var doc: [String: Param] = [:]
    for l in text.split(separator: "\n") where !l.hasPrefix("#") {
        let f = l.split(separator: " ").map(String.init)
        doc[f[0] + " " + f[1] + " " + f[2]] = P(f[3] + " " + f[4])
    }
    let m = MixerModel.cq
    var app: [String: Param] = [:]
    for c in m.channels {
        // The document lists one mute per FX unit, as "FX1".
        let muteID: String = { if case .fxReturn(let n) = c { return "fx\(n)" }; if case .fxSend(let n) = c { return "fx\(n)" }; return c.id }()
        app["mute \(muteID) -"] = m.mute(c)
        app["level \(c.id) main"] = m.level(c); app["pan \(c.id) main"] = m.pan(c)
        for b in m.buses { app["level \(c.id) \(b.id)"] = m.level(c, to: b); app["pan \(c.id) \(b.id)"] = m.pan(c, to: b) }
    }
    for n in 1...4 { doc["mute mgrp\(n) -"] = nil }           // mute groups aren't used
    check(doc.count > 350, "CQ document numbers loaded (\(doc.count))")
    for (k, v) in doc where app[k] != v { check(false, "CQ \(k): document \(v.msb) \(v.lsb), app \(String(describing: app[k]))") }
    for k in app.keys where doc[k] == nil { check(false, "CQ \(k) isn't in the document") }
    same(app.count, doc.count, "CQ numbers")
}
func cqLevel(_ c: Channel, _ b: Bus?, _ db: Double) -> [UInt8] {
    NRPN.set(MixerModel.cq.level(c, to: b) ?? P("7F 7F"), Levels.raw(db: db, law: .audio), channel: 1)
}
same(cqLevel(.input(12), .aux(2), -5), hex("B0 63 41 B0 62 49 B0 06 4E B0 26 40"), "CQ Ip12 to Out2 -5dB")
same(cqLevel(.aux(5), nil, 5), hex("B0 63 4F B0 62 05 B0 06 73 B0 26 40"), "CQ Out 5/6 +5dB")
same(cqLevel(.fxReturn(1), .fx(2), -15), hex("B0 63 4E B0 62 05 B0 06 36 B0 26 00"), "CQ FX1 to FX2 -15dB")
same(cqLevel(.dca(1), nil, -40), hex("B0 63 4F B0 62 20 B0 06 0F B0 26 40"), "CQ DCA1 -40dB")
same(MixerModel.cq.pan(.bluetooth, to: .aux(5)), P("53 30"), "CQ BT to Out 5/6 pan")
check(MixerModel.cq.channel("ip17") == nil && MixerModel.cq.bus("aux7") == nil && MixerModel.sq.channel("usb") == nil, "each mixer only has its own channels")
check(Layout.standard(.sq).repaired(for: .cq).layers[2].strips.prefix(3) == ["ip15", "ip16", ""], "an SQ layout can't put missing channels on a CQ")

// MARK: Levels
same(Levels.linear.count, 59, "linear table rows")
same(Levels.audio.count, Levels.linear.count, "audio table rows")
for law in [FaderLaw.linear, .audio] {
    let t = law == .linear ? Levels.linear : Levels.audio
    check(zip(t, t.dropFirst()).allSatisfy { $0.db < $1.db && $0.raw < $1.raw }, "\(law) table rises")
    for (db, raw) in t {
        same(Levels.raw(db: db, law: law), raw, "\(law) \(db) dB")
        check(abs(Levels.db(raw: raw, law: law) - db) < 0.001, "\(law) back from \(db) dB")
    }
    var last = -1
    for pos in 0...0x3FFF {
        let r = Levels.raw(position: pos, law: law)
        if r < last { check(false, "\(law) falls at \(pos)"); break }
        last = r
        if pos >= 200, abs(Levels.position(raw: r, law: law) - pos) > 64 { check(false, "\(law) position \(pos) comes back as \(Levels.position(raw: r, law: law))"); break }
    }
    same(Levels.raw(position: 0, law: law), 0, "\(law) bottom is off")
    same(Levels.raw(position: 0x3FFF, law: law), t.last!.raw, "\(law) top is +10")
    same(Levels.text(db: Levels.db(raw: 0, law: law)), "-inf", "\(law) off")
}
check(zip(Levels.linear, Levels.audio).allSatisfy { $0.raw > $1.raw }, "a wrong guess of audio taper is always quieter")
same(Levels.detect([0, 0]), nil, "no levels, no guess")
same(Levels.detect([0x62 << 7]), nil, "one level isn't enough for audio")
same(Levels.detect([0x62 << 7, 0x2E << 7 | 0x40]), .audio, "audio found")
same(Levels.detect([0x62 << 7, 0x76 << 7 | 0x5C]), .linear, "linear found")
for m in MixerModel.allCases {
    let c = m.panCentre
    same(Pan.text(c, centre: c), "CTR", "\(m) pan centre"); same(Pan.text(0, centre: c), "L100", "\(m) pan left"); same(Pan.text(Pan.full, centre: c), "R100", "\(m) pan right")
    same(Pan.turned(c - 30, by: 1, centre: c), c, "\(m) pan stops at the centre")
    same(Pan.turned(Pan.full, by: 5, centre: c), Pan.full, "\(m) pan stops at the end")
}
same([P("39 4B"), P("4C 65"), P("1F 7F")].map { Pan.text($0.number, centre: MixerModel.cq.panCentre) }, ["L10", "R20", "L50"], "CQ pan table")

// MARK: Parser
var parser = MIDIParser(), got: [[UInt8]] = []
parser.feed(hex("B0 63 40 62 00 06 76 FE 26 5C F0 00 01")) { got.append($0) }
parser.feed(hex("02 F8 F7 C0 05 90 10 7F F0 01 90 11 00")) { got.append($0) }
same(got, [hex("B0 63 40"), hex("B0 62 00"), hex("B0 06 76"), hex("B0 26 5C"), hex("F0 00 01 02 F7"), hex("C0 05"), hex("90 10 7F"), hex("90 11 00")], "running status, real time, split SysEx")
var reader = NRPNReader(channel: 1)
check(reader.read(hex("B0 26 11")) == nil && reader.read(hex("B1 63 40")) == nil, "stray data ignored")
#if os(macOS)
same(SurfaceMIDI.bytes(fromUMP: [0x20E30A0B, 0x30160000, 0x66151200, 0x30314142, 0x00000000]), hex("E3 0A 0B F0 00 00 66 15 12 00 41 F7"), "UMP to bytes")
#endif

// MARK: Extender messages
same(MCU.decode(hex("E3 00 62")), .fader(3, 0x62 << 7), "fader"); same(MCU.decode(hex("E8 00 62")), nil, "no ninth fader")
same(MCU.decode(hex("B0 11 03")), .knob(1, 3), "knob right"); same(MCU.decode(hex("B0 11 42")), .knob(1, -2), "knob left")
same(MCU.decode(hex("90 68 7F")), .touch(0, true), "touch"); same(MCU.decode(hex("90 6F 00")), .touch(7, false), "let go")
same(MCU.decode(hex("90 10 7F")), .mute(0, true), "mute"); same(MCU.decode(hex("80 18 40")), .select(0, false), "select up")
same(MCU.text(2, row: 1, "Café"), hex("F0 00 00 66 15 12 46 43 61 66 65 20 20 20 F7"), "display text")
same(MCU.text(0, row: 0, "Saxophone").count, 15, "long names are cut to 7")
same(SurfaceMIDI.pick(["IAC", "X-Touch INT", "X-Touch-Ext"]), "X-Touch-Ext", "picks the Extender")
same(SurfaceMIDI.pick(["IAC", "Morningstar MC6"]), nil, "nothing to pick")
for (t, want) in [("192.168.1.70", "ok"), (" 192.168.1.70 ", "ok"), ("192.168.1.70:5006", "ok"), ("", "no"), ("here", "no"), ("192.168.1", "no"), ("192.168.1.70:", "no"), ("192.168.1.70:0", "no"), ("192.168.1.70:65535", "no"), ("192.168.1.70:5:6", "no"), ("0.0.0.0", "no")] {
    same(NetworkExtender.Place(t) == nil ? "no" : "ok", want, "Extender's address “\(t)”")
}
same(NetworkExtender.Place("192.168.1.70")?.port, 5004, "the Extender's usual port")
same(NetworkExtender.packet([[0x90, 1, 127], [0xD0, 5]], sequence: 258, time: 3, from: 4), hex("80 61 01 02 00 00 00 03 00 00 00 04 06 90 01 7F 00 D0 05"), "a packet for the Extender")
do {    // whatever arrives, it must not crash or give out half a message
    var rng = SystemRandomNumberGenerator(), odd = 0
    for _ in 0..<40_000 {
        let p = [UInt8.random(in: 0x80...0xBF, using: &rng), 0x61] + (0..<Int.random(in: 10...60, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
        for m in NetworkExtender.messages(in: p) where m.isEmpty || m[0] >= 0x80 && m[0] < 0xF0 && m.count != (0xC0..<0xE0 ~= m[0] ? 2 : 3) { odd += 1 }
    }
    same(odd, 0, "odd packets")
}

// MARK: Controller, with a clock and a mixer made of closures
/// The message along the displays, as words.
func said(_ c: Controller) -> String { c.views().map { $0.bottom.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ") }

final class Rig {
    let c = Controller()
    var time: TimeInterval = 100
    var mixer: [Param: Int] = [:]
    var answers = true
    var sets: [(Param, Int)] = []
    var notes: [[UInt8]] = []
    var surface: [(String, [UInt8])] = []
    var law: FaderLaw
    private var parser = MIDIParser(), sel = (0, 0), coarse = 0, replies: [UInt8] = []

    init(law: FaderLaw = .linear, _ model: MixerModel = .sq) {
        self.law = law
        c.use(model, layout: .standard(model))
        c.now = { [unowned self] in time }
        c.toSurface = { [unowned self] in surface.append(($1, $0)) }
        c.toMixer = { [unowned self] b, _ in
            parser.feed(b) { m in
                guard m[0] == 0xB0 else { notes.append(m); return }
                switch m[1] {
                case 0x63: sel.0 = Int(m[2]); case 0x62: sel.1 = Int(m[2]); case 0x06: coarse = Int(m[2])
                case 0x26: let p = Param(sel.0, sel.1); mixer[p] = coarse << 7 | Int(m[2]); sets.append((p, coarse << 7 | Int(m[2])))
                case 0x60 where answers:
                    let p = Param(sel.0, sel.1)
                    replies += NRPN.set(p, value(p), channel: 1)
                default: break
                }
            }
        }
    }
    func value(_ p: Param) -> Int {
        if let v = mixer[p] { return v }
        if p.msb < 0x10 { return 0 }
        return p.msb >= 0x50 ? c.model.panCentre : Levels.raw(db: p.number % 2 == 0 ? -20 : 0, law: law)
    }
    func run(_ seconds: TimeInterval) {
        let end = time + seconds
        while time < end { time += 0.05; let r = replies; replies = []; if !r.isEmpty { c.mixerSent(r) }; c.tick() }
    }
    /// SELECT, held long enough for sends on an SQ.
    func hold(_ i: Int) { c.handle(.select(i, true)); run(0.6); c.handle(.select(i, false)) }
    func up() { c.surfaceConnected(); c.mixerConnected(); run(0.5); surface = [] }
    func change(_ p: Param, _ v: Int) { mixer[p] = v; c.mixerSent(NRPN.set(p, v, channel: 1)) }
    func motors(_ i: Int) -> [Int] { surface.filter { $0.0 == "f\(i)" }.map { Int($0.1[2]) << 7 | Int($0.1[1]) } }
    func db(_ p: Param) -> Double { Levels.db(raw: value(p), law: law) }
}

for law in [FaderLaw.linear, .audio] {
    let r = Rig(law: law)
    r.c.surfaceConnected()
    check(said(r.c).hasPrefix("Waiting for the SQ"), "says the mixer is missing")
    check(r.surface.allSatisfy { !$0.0.hasPrefix("f") }, "no motor moves without the mixer")
    r.c.mixerConnected(); r.run(0.5)
    same(r.sets.count, 0, "\(law): connecting sends no levels")
    same(r.c.law, law, "\(law): taper worked out")
    same(r.c.views()[7].top, "LR", "strip 8 is LR")
    same(r.c.views()[7].bottom, r.db(Channel.lr.level) == 0 ? "0.0dB" : "-20.0dB", "\(law): LR level shown")
    let ip1 = Channel.input(1).level
    // a fader moved without a finger doesn't send, and is put back
    r.surface = []
    r.c.handle(.fader(0, 16000)); r.run(1)
    same(r.sets.count, 0, "\(law): an untouched fader sends nothing")
    same(r.motors(0).count, 1, "\(law): and is put back once")
    // touched
    r.surface = []
    r.c.handle(.touch(0, true))
    for p in stride(from: 6000, through: 12544, by: 64) { r.c.handle(.fader(0, p)) }
    check(abs(r.db(ip1)) < 0.11, "\(law): fader at 0 dB sets 0 dB, got \(r.db(ip1))")
    check(r.motors(0).isEmpty, "\(law): motor still while touched")
    r.change(ip1, 0)                                            // a stale answer mid-move
    check(r.c.values[ip1] != 0, "\(law): an old answer can't fight the finger")
    r.mixer[ip1] = r.sets.last?.1
    r.c.handle(.touch(0, false)); r.run(1)
    check(r.motors(0).allSatisfy { abs($0 - 12544) <= 64 }, "\(law): no jump after letting go: \(r.motors(0))")
    // somebody moves it at the mixer
    r.surface = []
    r.change(ip1, Levels.raw(db: -10, law: law))
    same(r.motors(0).last.map { abs($0 - 0x3E << 7) < 64 }, true, "\(law): motor follows the mixer")
    // mute
    r.sets = []
    r.c.handle(.mute(0, true)); r.c.handle(.mute(0, false))
    check(r.sets.count == 1 && r.sets[0] == (Channel.input(1).mute, 1), "\(law): mute on")
    check(r.c.views()[0].mute, "mute light on"); r.run(1)
    r.change(Channel.input(1).mute, 0); check(!r.c.views()[0].mute, "mute light follows the mixer")
    // pan
    r.sets = []
    r.c.handle(.knob(0, -5)); same(r.c.views()[0].bottom, "L5", "pan shown while turning")
    r.run(2); check(r.c.views()[0].bottom.contains("dB"), "then the level again")
    r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false)); same(r.mixer[Channel.input(1).level.offset(0x800)], r.c.model.panCentre, "press centres the pan")
}

for law in [FaderLaw.linear, .audio] {    // the Extender drives a fader back to the last place it was told, soon after the finger lifts
    let r = Rig(law: law); r.up()
    let ip1 = Channel.input(1).level
    var told = -1
    /// Moves fader 1 by hand, lets go, and waits for its motor.
    func hand(_ stops: [Int]) -> Int {
        r.c.handle(.touch(0, true)); for p in stops { r.c.handle(.fader(0, p)); r.run(0.05) }
        r.c.handle(.touch(0, false)); r.run(3)
        told = r.motors(0).last ?? told
        return told
    }
    r.change(ip1, Levels.raw(db: 0, law: law)); told = r.motors(0).last ?? -1
    check(abs(told - 12544) < 64, "\(law): starts at 0 dB")
    for to in [9000, 4000, 0, 16380, 12544, 3000] {
        let at = hand([(to + told) / 2, to])
        check(abs(at - to) <= 64, "\(law): a fader left at \(to) stays there, not back at \(at)")
        check(abs(Levels.position(raw: r.value(ip1), law: law) - to) <= 64, "\(law): and so does the level")
    }
    // to the place the next layer wants, which still has to be told
    let next = Levels.position(raw: r.value(Channel.input(8).level), law: law)
    _ = hand([next]); r.change(ip1, 0); r.surface = []
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, next)); r.c.handle(.rec(1, true)); r.run(0.5); r.c.handle(.touch(0, false)); r.run(1)
    check(r.motors(0).last.map { abs($0 - next) <= 64 } ?? false, "\(law): told its place on a new layer even when it's already there")
}

do {    // an Extender whose touch sensors fail: faders that work without one
    let r = Rig(); r.up(); r.run(3)
    let two = Channel.input(2).level, zero = Levels.raw(db: 0, law: .linear), at0 = Levels.position(raw: zero, law: .linear)
    r.change(two, zero); r.run(2); r.sets = []; r.surface = []
    func slide(_ i: Int, _ stops: [Int], every: TimeInterval = 0.05) { for p in stops { r.c.handle(.fader(i, p)); r.run(every) } }
    func near(_ a: Int?, _ b: Int) -> Bool { a.map { abs($0 - b) <= 64 } ?? false }
    slide(1, [11000, 9000, 7000, 5000]); r.run(2)
    check(r.sets.isEmpty && r.value(two) == zero && near(r.motors(1).last, at0), "touch: needed, so a fader nobody is felt moving changes nothing and goes back")
    r.c.needsTouch = false; r.run(1); r.sets = []; r.surface = []
    slide(1, [11000, 9000, 7000, 5000])
    check(r.motors(1).isEmpty, "touch: not needed: its motor stays still while it moves"); r.run(2)
    check(near(Levels.position(raw: r.value(two), law: .linear), 5000) && near(r.motors(1).last, 5000), "touch: the level follows, and the fader stays where it's left")
    check(r.sets.allSatisfy { $0.0 == two }, "touch: and nothing else moves")
    slide(1, [6000, 8000]); r.run(0.45); slide(1, [9000]); r.run(0.6); slide(1, [10000]); r.run(2)
    check(near(Levels.position(raw: r.value(two), law: .linear), 10000), "touch: moves with short rests between them all count")
    r.sets = []; slide(1, [10040, 9960, 10080]); r.run(2); check(r.sets.isEmpty, "touch: a shiver isn't a move")
    r.change(two, zero); r.sets = []
    slide(1, [at0 - 3000, at0 - 1500, at0]); r.run(2); check(r.sets.isEmpty && r.value(two) == zero, "touch: a motor that reports its own move changes nothing")

    // A hand on it while the layer changes: the channel that lands there keeps its level.
    let nine = Channel.input(9).level; r.change(nine, 0); r.sets = []
    slide(1, [12000, 11500]); r.c.handle(.rec(1, true)); r.sets = []
    slide(1, [11400, 11300, 11200]); r.run(0.45); slide(1, [11100, 11000, 10900], every: 0.3); check(r.sets.isEmpty, "touch: a hand that stays on it moves nothing on the new layer")
    r.surface = []; r.run(3); check(r.value(nine) == 0 && near(r.motors(1).last, 0), "touch: and the fader goes to that channel's level")
    slide(1, [3000, 6000]); r.run(2); check(near(Levels.position(raw: r.value(nine), law: .linear), 6000), "touch: then it moves it")
    r.c.handle(.rec(0, true)); r.run(0.2); r.sets = []
    slide(1, [4000, 3000, 2000], every: 0.35); check(r.sets.isEmpty, "touch: grabbed while the motor is on its way, it waits until it's let go"); r.run(3)

    // Felt fingers work as always, and a lost packet that lets go of one no longer matters.
    r.change(two, zero); r.run(1)
    r.c.handle(.touch(1, true)); slide(1, [9000]); r.c.handle(.touch(1, false)); slide(1, [7000, 5000]); r.run(2)
    check(near(Levels.position(raw: r.value(two), law: .linear), 5000), "touch: let go of halfway through a move, the rest still counts")
    slide(1, [8000]); r.c.needsTouch = true; r.sets = []; slide(1, [9000]); r.run(2); check(r.sets.isEmpty && near(r.motors(1).last, 8000), "touch: needed again at once when it's turned on")
    r.c.needsTouch = false; r.run(2)

    // Nothing is sent when either end has just come back.
    r.sets = []; r.c.surfaceDisconnected(); r.c.surfaceConnected(); r.run(1.5); slide(1, [0, 16380, 200]); r.run(4)
    check(r.sets.isEmpty && near(r.motors(1).last, 8000), "touch: where an Extender says its faders are as it joins changes nothing")
    r.c.mixerDisconnected(); slide(1, [3000, 1000]); r.run(1); r.sets = []; r.c.mixerConnected(); r.run(4)
    check(r.sets.isEmpty && near(Levels.position(raw: r.value(two), law: .linear), 8000) && near(r.motors(1).last, 8000), "touch: nor one moved while the mixer was away")
}

do {    // the Extender only sends moves it feels no finger on when it's told to (a real one, 2026-12-16)
    let r = Rig(); r.c.surfaceConnected()
    func said() -> [[UInt8]] { defer { r.surface = [] }; return r.surface.filter { $0.0 == "touchless" }.map(\.1) }
    let off = hex("F0 00 00 66 15 0C 00 F7"), on = hex("F0 00 00 66 15 0C 01 F7")
    same(r.surface.first?.1, off, "touchless: off first of all, in case another app left it on"); _ = said()
    r.c.mixerConnected(); r.run(3)
    let two = Channel.input(2).level, zero = Levels.raw(db: 0, law: .linear), at0 = Levels.position(raw: zero, law: .linear)
    r.change(two, zero); r.run(2); same(said(), [], "touchless: not said again for nothing")
    r.sets = []; r.c.needsTouch = false; same(said(), [on], "touchless: on when faders may move without a touch")
    for i in 0..<MCU.strips { r.c.handle(.fader(i, 2000 + i * 900)) }       // it answers with where they are
    r.run(3); check(r.sets.isEmpty && r.value(two) == zero, "touchless: its answer moves nothing on the mixer")
    check(r.motors(1).last.map { abs($0 - at0) <= 64 } ?? false, "touchless: and a fader that's somewhere else goes back")
    r.surface = []; r.c.needsTouch = false; same(said(), [], "touchless: the same choice again says nothing")
    for p in [11000, 9000, 7000] { r.c.handle(.fader(1, p)); r.run(0.05) }
    check(r.motors(1).isEmpty, "touchless: a moving fader is left alone"); r.run(0.2)
    check(r.motors(1).last.map { abs($0 - 7000) <= 64 } ?? false, "touchless: told its new place within 0.25 s, before the Extender pulls it back")
    r.run(1); r.surface = []; r.c.repaintAll(); same(said(), [on], "touchless: said again by Resend Everything")
    r.c.surfaceDisconnected(); r.c.needsTouch = true; r.c.needsTouch = false; same(said(), [], "touchless: nothing while it's away")
    r.c.surfaceConnected(); same(said(), [on], "touchless: said to an Extender that comes back")
    r.c.needsTouch = true; same(said(), [off], "touchless: off when a touch is needed again")
    same(Controller.blank().last, off, "touchless: off when the app quits")
}

do {    // stereo pairs on an SQ: one strip each
    let rights: Set<Int> = [6, 18, 20, 22, 24, 28, 42, 44, 46, 48]
    func ids(_ n: ClosedRange<Int>, without: [Int] = []) -> [String] { n.filter { !without.contains($0) }.map { "ip\($0)" } }
    let plain = Layout.standard(.sq), l = plain.dealt(from: [], to: rights, on: .sq)
    same(l.layers.prefix(5).map(\.name), ["Ip 1-8", "Ip 9-15", "Ip 16-26", "Ip 27-34", "Ip 35-42"], "pairs: layer names")
    same(l.layers[0].strips, ids(1...8, without: [6]) + ["lr"], "pairs: 6 makes room for 8")
    same(l.layers[2].strips, ids(16...26, without: [18, 20, 22, 24]) + ["lr"], "pairs: four in a row")
    check(l.layers.allSatisfy { $0.strips.count == 8 } && l.layers[5...] == plain.layers[5...], "pairs: the other layers stay")
    same(l.dealt(from: rights, to: [], on: .sq), plain, "pairs: and back again")
    check(l.hasStandardLayers(for: .sq, without: rights) && !l.hasStandardLayers(for: .sq), "pairs: still the standard layers")
    let free = Layout.standard(.sq, keepLROnStrip8: false).dealt(from: [], to: [2], on: .sq)
    same(free.layers[0], .init(name: "Ip 1-9", strips: ids(1...9, without: [2])), "pairs: in banks of 8")
    same(free.layers[4].name, "Ip 34-41", "pairs: to the last one"); same(free.dealt(from: [2], to: [], on: .sq), .standard(.sq, keepLROnStrip8: false), "pairs: back to banks of 8")
    let all = plain.dealt(from: [], to: Set((1...24).map { $0 * 2 }), on: .sq)
    same(all.layers.prefix(5).map(\.name), ["Ip 1-14", "Ip 15-28", "Ip 29-42", "Ip 43-48", "Custom"], "pairs: nothing but pairs")
    same(all.layers[4].strips, Array(repeating: "", count: 7) + ["lr"], "pairs: which leaves a layer over"); same(all.dealt(from: Set((1...24).map { $0 * 2 }), to: [], on: .sq), plain, "pairs: and back from that")
    var mine = plain; mine.layers[0].name = "Band"; mine.layers[7].strips[0] = "grp1"
    let dealt = mine.dealt(from: [], to: rights, on: .sq)
    check(dealt.layers[0].name == "Band" && dealt.layers[0].strips == l.layers[0].strips && dealt.layers[7] == mine.layers[7], "pairs: my names and other layers are kept")
    same(dealt.dealt(from: rights, to: [], on: .sq), mine, "pairs: and come back")
    mine.layers[0].strips[0] = "ip40"; same(mine.dealt(from: [], to: rights, on: .sq), mine, "pairs: strips picked by hand stay put")
    same(Layout.standard(.cq).dealt(from: [], to: rights, on: .cq), .standard(.cq), "pairs: a CQ is left alone")

    let r = Rig(); r.up()
    r.c.handle(.touch(5, true)); r.c.handle(.fader(5, 9000)); r.sets = []
    r.c.pairsHeard(rights); r.run(0.5)
    r.c.handle(.fader(5, 15000)); same(r.sets.count, 0, "pairs: a finger already on a fader can't move the channel that lands there")
    r.c.handle(.touch(5, false)); r.run(1)
    same(r.c.views().map(\.top), ["Ip 1", "Ip 2", "Ip 3", "Ip 4", "Ip 5", "Ip 7", "Ip 8", "LR"], "pairs: no dead strip")
    r.c.handle(.touch(5, true)); r.c.handle(.fader(5, 12000)); r.c.handle(.touch(5, false)); same(r.sets.last?.0, Channel.input(7).level, "pairs: strip 6 is Ip 7")
    r.run(1); r.c.layout.layers[0].strips[0] = "ip6"; r.run(1)
    same(r.c.views()[0].top, "Ip 5", "pairs: a right half picked by hand gets its pair")
    r.sets = []; r.c.handle(.mute(0, true)); same(r.sets.last?.0, Channel.input(5).mute, "pairs: and works it")
    r.c.selectionHeard(.input(6)); same(r.c.views()[0].select, true, "pairs: selecting either half lights it"); r.c.soloHeard(.input(6), true); same(r.c.views()[0].solo, true, "pairs: so does solo")
    r.c.use(.sq, layout: .standard(.sq)); same(r.c.rightHalves, [], "pairs: forgotten with the mixer")
}

do {    // a mixer on another network, as after turning its DHCP off
    let here = [(address: Net.number("10.1.0.20") ?? 0, mask: Net.number("255.255.252.0") ?? 0)]
    same(MixerFinder.offNetwork("10.9.9.9", on: here), "this \(computer) is on 10.1.0.0 to 10.1.3.255", "network: a mixer elsewhere is MS-211, with this Mac's range")
    same(MixerFinder.offNetwork("10.1.3.200", on: here), nil, "network: one in range isn't")
    same(MixerFinder.offNetwork("127.0.0.1", on: []), nil, "network: nor is this computer")
    same(MixerFinder.offNetwork("10.9.9.9", on: []), "this \(computer) isn't on a network", "network: none at all")
    same(MixerFinder.offNetwork("mixer", on: here), nil, "network: a name isn't an address, which is another problem")
    same(MixerFinder.broadcasts().contains(0x7FFF_FFFF), false, "network: never asks the loopback")
}

do {    // the SQ's own layers, as "Use SQ Layers"
    // As an SQ-5 starts: A and B inputs, C the rest and the FX returns, D mixes, E LR, matrices and DCAs, F empty.
    var b = [UInt8](repeating: 0, count: MixerModel.sq.map.size)
    func layer(_ l: Int, _ strips: [(UInt8, Int)]) {
        b[104 + l * 97] = 0xFF
        for (s, (kind, n)) in strips.enumerated() { b[104 + l * 97 + 1 + s * 3] = kind; b[104 + l * 97 + 2 + s * 3] = UInt8(n) }
    }
    let ones = { (places: [Int]) in places.map { (UInt8(1), $0) } }
    layer(0, ones(Array(0..<16))); layer(1, ones(Array(16..<32))); layer(2, ones(Array(0x20...0x28) + [0x2A, 0x2C, 0x2E] + Array(0x40...0x43)))
    layer(3, ones(Array(0x58...0x5F) + Array(0x48...0x4B) + Array(0x6B...0x6E))); layer(4, ones([0x68, 0x73, 0x74, 0x75]) + (0..<8).map { (2, $0) })
    for l in 5..<8 { layer(l, []) }
    let heard = MixerSnapshot(b, from: .sq)?.layers ?? []
    same(heard.count, 6, "SQ layers: A to F"); check(heard.allSatisfy { $0.count == 32 }, "SQ layers: 32 strips each, as an SQ-7 has")
    same(Array(heard[0].prefix(16)), (1...16).map { "ip\($0)" }, "SQ layers: A")
    same(Array(heard[2].prefix(17)), (33...41).map { "ip\($0)" } + ["ip43", "ip45", "ip47"] + (1...4).map { "fxr\($0)" } + [""], "SQ layers: a stereo pair is one strip")
    same(Array(heard[3].prefix(16)), (1...8).map { "aux\($0)" } + (1...4).map { "grp\($0)" } + (1...4).map { "fxs\($0)" }, "SQ layers: auxes, groups and FX sends")
    same(Array(heard[4].prefix(12)), ["lr", "mtx1", "mtx2", "mtx3"] + (1...8).map { "dca\($0)" }, "SQ layers: LR, matrices and DCAs")
    check(heard[5].allSatisfy(\.isEmpty), "SQ layers: F is empty")
    b[104 + 1] = 9; same(MixerSnapshot(b, from: .sq)?.layers[0][0], "", "SQ layers: a strip it doesn't know is empty"); b[104 + 1] = 1
    same(MixerSnapshot([UInt8](repeating: 0, count: MixerModel.sq.map.size), from: .sq)?.layers, [], "SQ layers: none when there's nothing in them")
    same(MixerSnapshot([UInt8](repeating: 1, count: MixerModel.cq.map.size), from: .cq)?.layers, [], "SQ layers: none on a CQ")
    same(MixerSnapshot.layerKey(NativeFrame(kind: 0xF7, body: [8, 9, 0x0E, 3, 0, 0, 0])), 3, "SQ layers: D pressed on the SQ")
    same(MixerSnapshot.layerKey(NativeFrame(kind: 0xF7, body: [8, 9, 0x0E, 6, 0, 0, 0])), nil, "SQ layers: there's no G")
    same(MixerSnapshot.layerKey(NativeFrame(kind: 0xF7, body: [8, 9, 0x0C, 3, 0, 1, 3])), nil, "SQ layers: selecting isn't a layer")

    let r = Rig(); r.up()
    r.c.layersHeard(heard); r.c.layerKeyHeard(1)
    check(!r.c.followsMixer && r.c.layers.count == 8 && r.c.layer == 0, "SQ layers: heard, but not used until asked")
    r.c.layout.followsMixer = true; r.run(1)
    same(r.c.layers.indices.map(r.c.layerTitle), ["A: faders 1-7", "A: faders 8-14", "A: faders 15-16", "B: faders 1-7", "B: faders 8-14", "B: faders 15-16",
        "C: faders 1-7", "C: faders 8-14", "C: faders 15-16", "D: faders 1-7", "D: faders 8-14", "D: faders 15-16", "E: faders 1-7", "E: faders 8-12", "F: empty"],
         "SQ layers: in sevens, with LR on strip 8")
    same(r.c.layer, 3, "SQ layers: starting on the layer last pressed on the SQ")
    same(r.c.views().map(\.top), (17...23).map { "Ip \($0)" } + ["LR"], "SQ layers: B's first seven")
    same(r.c.views().map(\.rec), [false, true, false, false, false, false, false, true], "SQ layers: REC 2 is lit for B, REC 8 as there's more")
    func rec(_ i: Int) { r.c.handle(.rec(i, true)); r.c.handle(.rec(i, false)) }
    rec(7); same(r.c.layer, 4, "SQ layers: REC 8 goes on along B"); same(r.c.views().map(\.rec), [false, true, false, false, false, false, true, true], "SQ layers: and REC 7 lights to come back")
    rec(7); rec(7); same(r.c.layer, 5, "SQ layers: and stops at its end"); same(r.c.views()[2].top, "", "SQ layers: blank after strip 16")
    rec(6); same(r.c.layer, 4, "SQ layers: REC 7 goes back")
    rec(1); same(r.c.layer, 3, "SQ layers: REC 2 again starts B over")
    rec(4); same(r.c.target(4)?.channel, .dca(1), "SQ layers: a DCA on E"); same(r.c.target(0)?.channel, .lr, "SQ layers: and LR where the SQ has it")
    rec(5); same(r.c.layer, 14, "SQ layers: F, though it's empty"); check(r.c.views().prefix(7).allSatisfy { $0.top.isEmpty }, "SQ layers: nothing on it")
    r.run(3); r.c.layerKeyHeard(3); same(r.c.layer, 9, "SQ layers: a layer key on the SQ moves the Extender"); same(said(r.c), "Layer D faders 1-7", "SQ layers: and says so")
    rec(7); r.c.layerKeyHeard(3); same(r.c.layer, 10, "SQ layers: but not back from further along the same layer")
    r.c.handle(.touch(2, true)); r.c.handle(.fader(2, 9000)); r.sets = []
    r.c.layerKeyHeard(0); r.c.handle(.fader(2, 15000)); same(r.sets.count, 0, "SQ layers: a finger left on a fader can't move what lands there")
    r.c.handle(.touch(2, false)); r.run(1)
    var changed = heard; changed[0][0] = ""; r.c.layersHeard(changed); same(r.c.views()[0].top, "", "SQ layers: a change on the SQ shows")
    rec(7); changed[0][1] = ""; r.c.layersHeard(changed); same(r.c.layer, 1, "SQ layers: staying where it was")
    r.c.layout.keepLROnStrip8 = false
    same(r.c.layers.indices.map(r.c.layerTitle).prefix(3), ["A: faders 1-8", "A: faders 9-16", "B: faders 1-8"], "SQ layers: in eights when strip 8 is free")
    r.c.layersHeard([]); check(!r.c.followsMixer && r.c.layers == r.c.layout.layers, "SQ layers: the app's own until the SQ sends them")
    r.c.layersHeard(heard); check(r.c.followsMixer, "SQ layers: back")
    r.c.use(.sq, layout: r.c.layout); check(!r.c.followsMixer && r.c.mixerLayers.isEmpty, "SQ layers: forgotten with the mixer")
    r.c.layersHeard(heard); r.c.layout.followsMixer = false; check(!r.c.followsMixer && r.c.layer == 0, "SQ layers: turned off")

    // Stealing them: how they're dealt onto the app's 8 layers
    func ips(_ r: ClosedRange<Int>) -> [String] { r.map { "ip\($0)" } }
    func stolen(_ l: [[String]], keepLR: Bool = true) -> StolenLayers? { StolenLayers(l, keepLR: keepLR) }
    let full = stolen(heard)
    same(full?.layers.map(\.name), ["SQ A", "SQ A 2", "SQ A-B", "SQ B", "SQ B-C", "SQ C", "SQ C-D", "SQ D"], "steal: too many, so they run on into each other")
    same(full?.layers[2].strips, ips(15...21) + ["lr"], "steal: the end of A, then B"); same(full?.layers[7].strips, (2...8).map { "aux\($0)" } + ["lr"], "steal: the last that fits")
    same(full?.count, 75, "steal: 75 channels, LR not counted"); same(full?.used, 8, "steal: all 8 layers")
    same(full?.left, (1...4).map { "grp\($0)" } + (1...4).map { "fxs\($0)" } + (1...3).map { "mtx\($0)" } + (1...8).map { "dca\($0)" }, "steal: what's left out, in order")
    same(full?.short, "19 of 75\ndon't fit", "steal: and says so")
    check(full?.explained(keepLR: true) { $0.uppercased() }.contains("19 of the SQ's 75 channels don't fit and are left out: GRP1, GRP2") == true, "steal: by name")
    let eights = stolen(heard, keepLR: false)
    same(eights?.left.count, 12, "steal: in eights more fit"); same(eights?.layers[0].strips, ips(1...8), "steal: with strip 8 free"); same(eights?.layers[7].strips.last, "fxs4", "steal: to the end of D")
    let small = stolen([["ip3", "", "lr", "ip9"] + ips(11...18), ["ip3", "dca1"], Array(repeating: "", count: 32), ["lr"], [], []])
    same(small?.layers.prefix(4).map(\.name), ["SQ A", "SQ A 2", "SQ B", "Custom"], "steal: when they fit, each of the SQ's starts a new one")
    same(small?.layers[0].strips, ["ip3", "ip9"] + ips(11...15) + ["lr"], "steal: gaps are closed, and LR is on strip 8 already"); same(small?.layers[1].strips, ips(16...18) + ["", "", "", "", "lr"], "steal: the rest of A")
    same(small?.layers[2].strips.prefix(2), ["ip3", "dca1"], "steal: a channel can be on two"); same(small?.used, 3, "steal: 3 layers"); same(small?.left, [], "steal: nothing left out")
    same(small?.short, "Fills layers 1-3", "steal: where they go"); same(small?.layers.count, 8, "steal: always 8"); same(small?.layers[7].strips, ["", "", "", "", "", "", "", "lr"], "steal: the rest are empty")
    let same6 = stolen(Array(repeating: ips(1...14), count: 6))
    same(same6?.used, 2, "steal: repeats go in once when they wouldn't fit"); same(same6?.left, [], "steal: and then nothing's left out")
    same(stolen([["lr"], []])?.used, nil, "steal: LR alone is nothing to steal"); same(stolen([["lr"], []], keepLR: false)?.layers[0].strips.first, "lr", "steal: unless strip 8 is free")
    same(stolen([])?.used, nil, "steal: nothing heard")
    same(stolen([["ip1"]])?.places, "layer 1", "steal: one layer")

    // On the Extender
    let s = Rig(); s.up()
    func press(_ e: (Bool) -> SurfaceEvent) { s.c.handle(e(true)); s.c.handle(e(false)) }
    func both() { s.c.handle(.rec(6, true)); s.c.handle(.rec(7, true)); s.c.handle(.rec(7, false)); s.c.handle(.rec(6, false)) }
    func tops() -> [String] { s.c.views().map { $0.top.trimmingCharacters(in: .whitespaces) } }
    same(s.c.stealable, nil, "steal: not before the SQ's layers are heard")
    s.c.layersHeard(heard); let mine = s.c.layout
    check(s.c.stealable != nil, "steal: from the menu with or without Use SQ Layers")
    both(); check(tops()[6] != "YES", "steal: REC 7 and 8 only ask with Use SQ Layers"); same(s.c.layer, 7, "steal: they pick layers as ever")
    s.c.layout.followsMixer = true; s.run(4)
    press { .rec(1, $0) }; press { .rec(7, $0) }; same(s.c.layerTitle(s.c.layer), "B: faders 8-14", "steal: somewhere along B")
    both(); same(tops(), ["Steal", "SQ", "layers?", "", "", "", "YES", "NO"], "steal: both together ask")
    same(s.c.views().map { $0.bottom.trimmingCharacters(in: .whitespaces) }, ["19 of", "75", "don't", "fit", "", "", "SELECT", "SELECT"], "steal: saying what won't fit")
    same(s.c.views().map(\.select), [false, false, false, false, false, false, true, true], "steal: SELECT 7 and 8 light"); same(s.c.views().map(\.colour).suffix(2), [2, 1], "steal: in green and red")
    same(s.c.layerTitle(s.c.layer), "B: faders 8-14", "steal: the layer is where it was"); check(s.c.followsMixer, "steal: nothing has changed yet")
    press { .select(7, $0) }; check(s.c.followsMixer && tops()[6] != "YES", "steal: SELECT 8 is no"); same(said(s.c), "Layers left as they were", "steal: and says so")
    s.run(4); both(); s.run(Controller.askFor - 1); same(tops()[6], "YES", "steal: it waits"); s.run(1.5); check(tops()[6] != "YES" && s.c.followsMixer, "steal: for 10 seconds, then it's no")
    both(); press { .rec(0, $0) }; check(tops()[6] != "YES", "steal: another REC is no as well"); same(s.c.layerTitle(s.c.layer), "A: faders 1-7", "steal: and picks its layer")
    s.run(4); both(); s.c.mixerDisconnected(); s.c.mixerConnected(); check(tops()[6] != "YES", "steal: losing the mixer is no"); s.up(); s.run(1)
    s.c.handle(.rec(6, true)); s.c.handle(.rec(6, false)); s.c.handle(.rec(7, true)); s.c.handle(.rec(7, false)); check(tops()[6] != "YES", "steal: one after the other isn't both")
    // REC held does something too, so presses wait to be let go
    s.c.layout.jobs = ["rec hold": "spill"]; s.run(4)
    both(); same(tops()[6], "YES", "steal: asks when holding REC spills"); s.run(1); check(s.c.spilled == nil && tops()[6] == "YES", "steal: and nothing is spilled")
    s.c.handle(.rec(6, true)); s.c.handle(.rec(6, false)); s.c.handle(.rec(6, true)); s.c.handle(.rec(7, true)); s.run(1); check(s.c.spilled == nil, "steal: not even holding both"); s.c.handle(.rec(6, false)); s.c.handle(.rec(7, false))
    same(tops()[6], "YES", "steal: asking again")
    s.sets = []; press { .select(6, $0) }
    check(!s.c.followsMixer && !s.c.layout.followsMixer, "steal: SELECT 7 is yes, and the app's own layers are in use"); same(s.c.layers, full?.layers, "steal: which are the SQ's now")
    same(s.c.layer, 0, "steal: starting on the first"); same(said(s.c), "SQ layers now on layers 1-8", "steal: and says so"); same(s.sets.count, 0, "steal: nothing is sent to the mixer")
    same(s.c.layout.jobs, ["rec hold": "spill"], "steal: Buttons and Knobs are kept"); same(s.c.layout.buses, mine.buses, "steal: and the sends buses")
    press { .rec(3, $0) }; same(s.c.target(0)?.channel, .input(22), "steal: one press to Ip 22")
    s.c.layersHeard([]); same(s.c.layers, full?.layers, "steal: they stay without the SQ")
    s.c.layout.jobs = ["rec press": "open"]; s.c.layersHeard(heard); s.c.layout.followsMixer = true; both(); check(tops()[6] != "YES", "steal: not when REC doesn't pick layers")
    let cq = Rig(); cq.c.use(.cq, layout: .standard(.cq)); cq.c.layersHeard(heard); same(cq.c.stealable, nil, "steal: not on a CQ")
}
for (text, cells) in [("Waiting for the SQ", ["Waiting", "for the", "SQ"]), ("Layer 2\nIp 9-16", ["Layer 2", "Ip 9-16"]),
                      ("Kick drum\nopen. Knob 1: turn = pages, press = back", ["Kick", "drum", "open.", "Knob 1:", "turn =", "pages,", "press =", "back"]),
                      ("main settings", ["main", "sett-", "ings"]), ("high-pass", ["high-", "pass"]), ("compressor", ["compr-", "essor"]),
                      ("Extraordinarily", ["Extrao-", "rdina-", "rily"])] {
    same(Controller.cells(text), cells, "displays: \(text.replacingOccurrences(of: "\n", with: " / "))")
}
same(Controller.message("one two three four five six seven eight nine ten"), ["one two", " three ", "four fi", "ve six ", "seven e", "ight ni", "ne ten ", "       "], "displays: too long for words, as many letters as fit")
same(Controller.message("aa\nbbbb cccc dddd eeee ffff gggg hhhh iiii"), ["aa bbbb", "cccc", "dddd", "eeee", "ffff", "gggg", "hhhh", "iiii"].map { $0.padding(toLength: 7, withPad: " ", startingAt: 0) }, "displays: a break is dropped before words are")

do {    // layers and sends
    let r = Rig(); r.up()
    r.c.handle(.touch(2, true)); r.c.handle(.fader(2, 9000)); r.sets = []
    r.c.handle(.rec(1, true))
    same(r.c.layer, 1, "REC 2 picks layer 2")
    r.run(0.5)
    r.c.handle(.fader(2, 15000))
    same(r.sets.count, 0, "a finger left on a fader can't move the new layer's channel")
    r.c.handle(.touch(2, false)); r.run(0.2); r.c.handle(.touch(2, true)); r.c.handle(.fader(2, 15000))
    same(r.sets.last?.0, Channel.input(10).level, "after lifting, it controls the new channel")
    r.c.handle(.touch(2, false)); r.run(1)
    check(r.c.views()[1].rec && !r.c.views()[0].rec, "REC light shows the layer")
    r.hold(2); same(r.c.bus, .aux(3), "holding SELECT 3 picks Aux 3")
    same(said(r.c), "Sends on faders: Aux 3", "says so")
    r.run(3); r.sets = []
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 10000)); r.c.handle(.touch(0, false))
    same(r.sets.last?.0, Channel.input(8).send(to: .aux(3)), "fader 1 is now Ip 8's send")
    r.c.handle(.mute(7, true)); same(r.sets.last?.0, Channel.aux(3).mute, "strip 8 is the Aux 3 master")
    r.run(1)
    r.c.handle(.rec(7, true)); r.run(0.5)
    same(r.c.views()[0].fader, 0, "DCAs have no sends, so their strips rest")
    r.sets = []; r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 9000)); r.c.handle(.mute(0, true)); r.c.handle(.touch(0, false))
    same(r.sets.count, 0, "and send nothing")
    r.hold(2); same(r.c.bus, nil, "holding it again goes back to LR")
    r.run(0.5); r.sets = []; r.c.handle(.mute(0, true)); same(r.sets.last?.0, Channel.dca(1).mute, "DCA 1 mute")
}

do {    // selecting on the mixer
    let r = Rig(); r.up()
    var asked: [Channel] = [], can = true
    r.c.toSelect = { c, _ in asked.append(c); return can }
    func press(_ i: Int) { r.c.handle(.select(i, true)); r.run(0.1); r.c.handle(.select(i, false)) }
    func lit() -> [Int] { r.c.views().enumerated().filter { $0.1.select }.map(\.0) }
    press(2); same(asked, [.input(3)], "a short SELECT 3 selects input 3"); same(r.c.bus, nil, "and leaves the main mix on the faders")
    same(lit(), [], "nothing lights until the mixer says so")
    r.c.selectionHeard(.input(3)); same(lit(), [2], "then SELECT 3 does")
    r.c.selectionHeard(.input(5)); same(lit(), [4], "a Sel key on the mixer moves the light")
    r.c.handle(.rec(1, true)); same(lit(), [], "its channel isn't on layer 2"); r.c.handle(.rec(0, true)); same(lit(), [4], "but is still selected")
    press(7); same(asked.last, .lr, "strip 8 selects LR"); same(r.sets.count, 0, "selecting sends no level, mute or pan")
    asked = []; r.c.handle(.select(1, true)); r.run(0.45); same(r.c.bus, nil, "not held long enough yet"); r.run(0.2); same(r.c.bus, .aux(2), "half a second puts the sends on the faders")
    r.c.handle(.select(1, false)); check(asked.isEmpty && r.c.bus == .aux(2), "letting go does nothing more")
    var seen: Set<Bool> = []; for _ in 0..<24 { r.run(0.05); seen.insert(r.c.views()[1].select) }
    same(seen, [true, false], "its light blinks"); check(r.c.views()[4].select, "the selected channel's stays on")
    r.surface = []; r.run(2); check((3...5).contains(r.surface.filter { $0.0 == "e1" }.count), "two changes a second: \(r.surface.filter { $0.0 == "e1" }.count)")
    press(7); same(asked, [.aux(2)], "strip 8 is aux 2's master now, so that's selected")
    r.hold(1); same(r.c.bus, nil, "held again: the main mix"); r.run(3)
    asked = []; r.c.handle(.select(0, true)); r.c.handle(.rec(1, true)); r.c.handle(.select(0, false)); r.run(1)
    check(asked.isEmpty && r.c.bus == nil, "changing layer with SELECT down cancels it"); r.c.handle(.rec(0, true)); r.run(3)
    can = false; press(0); check(said(r.c).hasPrefix("Can't select Ip 1 on the SQ"), "says when it can't"); can = true
    r.c.layout.buses[3] = ""; r.run(3); r.hold(3); check(r.c.bus == nil && said(r.c) == "Strip 4 has no sends bus", "says when there's no bus on it"); r.run(3)
    // With a channel open, the knobs follow SELECT.
    func all(_ c: Channel) -> [MixerControl: Int] { Dictionary(uniqueKeysWithValues: MixerControl.list(for: c, on: .sq).map { ($0, $0.range.lowerBound) }) }
    r.c.settingsRead(["ip1": all(.input(1)), "ip2": all(.input(2)), "lr": all(.lr)]); asked = []
    press(1); check(r.c.opened == nil, "SELECT alone doesn't open a channel")
    r.c.handle(.knobPress(0, true)); r.run(0.6); r.c.handle(.knobPress(0, false)); check(r.c.opened == .input(1) && asked == [.input(2), .input(1)], "opening a channel selects it too")
    r.c.handle(.knob(0, 1)); r.run(0.4); r.c.handle(.knob(0, 1)); r.run(0.4); same(r.c.pageInfo?.title, "compressor", "on the compressor page")
    press(1); check(r.c.opened == .input(2) && r.c.pageInfo?.title == "compressor", "SELECT 2 moves the knobs to input 2's compressor")
    press(7); check(r.c.opened == .lr && r.c.pageInfo?.title == "compressor" && r.c.page == 1, "and to LR's, which is on another page")
    press(2); same(r.c.opened, .lr, "a channel whose settings aren't known is only selected"); same(asked.last, .input(3), "on the mixer")
    r.c.selectionHeard(.input(1)); same(r.c.opened, .lr, "the mixer's own Sel keys don't move the knobs")
    var both: Set<[Int]> = []; for _ in 0..<24 { r.run(0.05); both.insert(lit()) }
    same(both, [[0], [0, 7]], "the open channel's SELECT blinks, and the one selected on the mixer stays on")
    r.surface = []; r.run(2); check((3...5).contains(r.surface.filter { $0.0 == "e7" }.count), "on the Extender too, twice a second: \(r.surface.filter { $0.0 == "e7" }.count)")
    asked = []; r.c.handle(.select(0, true)); r.c.mixerDisconnected(); r.c.handle(.select(0, false)); press(0)
    check(asked.isEmpty && r.c.selected == nil, "nothing is selected while the mixer is away")

    func heard(_ s: String) -> Channel?? { MixerSnapshot.selected(NativeFrame(kind: 0xF7, body: hex(s))) }
    check(heard("34 34 0C 01 04 01 00") == .some(.input(5)) && heard("34 34 0C 01 58 01 00") == .some(.aux(1)) && heard("34 34 0C 01 68 01 00") == .some(.lr), "what an SQ-5 says when a Sel key is pressed")
    check(heard("34 34 0C 01 FF 01 00") == .some(nil), "an FX send selected"); check(heard("08 09 0C 04 00 01 04") == nil && heard("34 34 0C 00 04 01 00") == nil, "nothing else counts")
    same(NativeRequest.select(strip: 2, place: 2).bytes, hex("F7 08 09 0C 02 00 01 02"), "what a real SQ-5 took")
}

do {    // an SQ selects by strip, on the layer it's showing, whichever channel it's asked for
    let r = Rig(); r.up()
    func pad(_ ids: [String]) -> [String] { ids + Array(repeating: "", count: 32 - ids.count) }
    let layers = [pad((1...16).map { "ip\($0)" }), pad((17...32).map { "ip\($0)" }), pad(["ip40", "ip1"]), pad([]), pad([]), pad([])]
    var shown = 1, asked: [String] = [], answers: [Channel] = []         // it's on layer B, and hasn't said
    r.c.toSelect = { c, s in
        asked.append("\(c.id)@\(s + 1)")
        if let got = MixerModel.sq.channel(layers[shown][s]) { answers.append(got) }
        return true
    }
    func sq() { while !answers.isEmpty { r.c.selectionHeard(answers.removeFirst()) } }      // its answers, after the asking
    func press(_ i: Int) { r.c.handle(.select(i, true)); r.run(0.1); r.c.handle(.select(i, false)); sq() }
    r.c.layersHeard(layers); r.c.selectionHeard(.input(20))
    check(r.c.sqLayers.isUnknown, "SQ select: which layer it's on isn't known yet")
    press(2); same(asked, ["ip3@3", "ip20@4"], "SQ select: Ip 3 from strip 3 picks Ip 19, so it's on layer B, and Ip 20 is put back")
    same(r.c.sqLayers.known, 1, "SQ select: it's on layer B"); same(r.c.selected, .input(20), "SQ select: Ip 20 is selected again")
    same(said(r.c), "Ip 3 isn't on the SQ's layer B", "SQ select: says why")
    r.run(3); asked = []; press(2); check(asked.isEmpty && said(r.c) == "Ip 3 isn't on the SQ's layer B", "SQ select: then nothing is sent for it")
    func all(_ c: Channel) -> [MixerControl: Int] { Dictionary(uniqueKeysWithValues: MixerControl.list(for: c, on: .sq).map { ($0, $0.range.lowerBound) }) }
    r.c.settingsRead(["ip1": all(.input(1)), "ip3": all(.input(3))]); r.run(3)
    r.c.handle(.knobPress(0, true)); r.run(0.6); r.c.handle(.knobPress(0, false)); sq()
    check(r.c.opened == .input(1) && asked.isEmpty, "SQ select: a channel off its layer still opens")
    press(2); check(r.c.opened == .input(3) && asked.isEmpty && !said(r.c).contains("isn't"), "SQ select: and the knobs follow SELECT to another")
    r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false)); same(r.c.opened, nil, "SQ select: closed again")
    r.c.show(layer: 2); press(3); same(asked, ["ip18@2"], "SQ select: Ip 18 is on strip 2 of layer B"); same(r.c.selected, .input(18), "SQ select: and is selected")
    r.c.layerKeyHeard(0); shown = 0; r.c.show(layer: 0); asked = []
    press(2); same(asked, ["ip3@3"], "SQ select: its layer A key was pressed, so Ip 3 is on strip 3"); same(r.c.selected, .input(3), "SQ select: selected")
    shown = 2; asked = []                                              // it moves to layer C without saying
    press(0); same(asked, ["ip1@1", "ip1@2"], "SQ select: Ip 40 answers, so it's on layer C, where Ip 1 is on strip 2")
    same(r.c.sqLayers.known, 2, "SQ select: layer C"); same(r.c.selected, .input(1), "SQ select: Ip 1 selected")
    r.c.selKeyHeard(strip: 4, .input(21)); same(r.c.sqLayers.known, 1, "SQ select: its own Sel key on Ip 21, strip 5, says layer B")
    r.c.selKeyHeard(strip: 0, nil); same(r.c.sqLayers.known, 1, "SQ select: one with no channel says nothing")
    r.c.selectionHeard(.input(9)); asked = []; shown = 1; press(2); same(asked, [], "SQ select: not sent while it's known to be elsewhere")
    r.c.mixerDisconnected(); check(r.c.sqLayers.isUnknown, "SQ select: forgotten when the mixer goes")
    var g = SQLayerGuess(); g.heard("ip99", strip: 0, in: layers); check(g.isUnknown, "SQ select: a channel on no layer says nothing")
    g.heard("ip1", strip: 0, in: layers); same(g.choices, [0], "SQ select: Ip 1 on strip 1 is layer A only")
    g.layerKey(7); same(g.choices, [0], "SQ select: no such layer key"); same(g.strip(of: "ip17", in: layers), nil, "SQ select: Ip 17 isn't on A")
    same(SQLayerGuess().strip(of: "ip1", in: layers), 0, "SQ select: unknown, the first layer with it")
    func selKey(_ s: String) -> (Int, Channel?)? { MixerSnapshot.selKey(NativeFrame(kind: 0xF7, body: hex(s))).map { ($0.strip, $0.channel) } }
    check(selKey("08 09 0C 03 00 01 12").map { $0.0 == 3 && $0.1 == .input(19) } == true, "SQ select: its Sel key, strip 4 on layer B")
    check(selKey("08 09 0C 0C 00 01 6B").map { $0.0 == 12 && $0.1 == .fxSend(1) } == true, "SQ select: an FX send's")
    check(selKey("08 09 0E 01 00 00 00") == nil && selKey("34 34 0C 01 04 01 00") == nil, "SQ select: nothing else is a Sel key")
}

do {    // an SQ-Rack: SELECT may move its layer, as it has no faders to move
    let r = Rig(); r.up()
    func pad(_ ids: [String]) -> [String] { ids + Array(repeating: "", count: 32 - ids.count) }
    let layers = [pad((1...16).map { "ip\($0)" }), pad((17...32).map { "ip\($0)" }), pad(["ip40", "ip1"]), pad([]), pad([]), pad([])]
    var shown = 1, asked: [String] = [], answers: [Channel] = [], moved: [Int] = [], can = true
    r.c.toSelect = { c, s in
        asked.append("\(c.id)@\(s + 1)")
        if let got = MixerModel.sq.channel(layers[shown][s]) { answers.append(got) }
        return true
    }
    r.c.toShowLayer = { l in guard can else { return false }; moved.append(l); shown = l; return true }
    func sq() { while !answers.isEmpty { r.c.selectionHeard(answers.removeFirst()) } }
    func press(_ i: Int) { r.c.handle(.select(i, true)); r.run(0.1); r.c.handle(.select(i, false)); sq() }
    r.c.layersHeard(layers)
    press(2); check(moved.isEmpty && asked == ["ip3@3"] && r.c.selected == .input(19), "SQ-Rack: an SQ with faders never has its layer moved")
    r.run(3); r.c.sqIsRack = true; asked = []
    press(2); same(moved, [0], "SQ-Rack: Ip 3 isn't on layer B, so the rack shows A"); same(asked, ["ip3@3"], "SQ-Rack: then strip 3")
    same(r.c.selected, .input(3), "SQ-Rack: Ip 3 selected"); same(r.c.sqLayers.known, 0, "SQ-Rack: on layer A now")
    press(2); same(moved, [0], "SQ-Rack: already there, so it isn't moved again")
    r.c.show(layer: 2); press(5); same(moved, [0, 1], "SQ-Rack: Ip 20 is on B"); same(r.c.selected, .input(20), "SQ-Rack: and selected")
    r.c.mixerDisconnected(); r.c.mixerConnected(); r.run(0.5); shown = 2; asked = []     // back, on a layer the app doesn't know
    r.c.show(layer: 0); press(0); check(moved.last == 0 && asked == ["ip1@1"] && r.c.selected == .input(1), "SQ-Rack: its layer unknown, it's moved before selecting, so nothing else is picked first")
    r.run(3); press(7); check(said(r.c).hasSuffix("isn't on any SQ layer") && asked == ["ip1@1"], "SQ-Rack: LR, on none of its layers, can't be selected: \(said(r.c))")
    r.run(3); can = false; r.c.show(layer: 2); press(5); check(said(r.c).hasPrefix("Can't select Ip 20 on the SQ") && asked == ["ip1@1"], "SQ-Rack: says when its layer can't be moved")
    same(NativeRequest.layer(1).bytes, hex("F7 08 09 0E 01 00 00 00"), "SQ-Rack: what it took for layer B")
    var g = SQLayerGuess(); g.layerKey(1)
    check(g.place(of: "ip3", in: layers).map { $0.layer == 0 && $0.strip == 2 } == true && g.place(of: "ip18", in: layers).map { $0.layer == 1 && $0.strip == 1 } == true, "SQ-Rack: where a channel is, its own layer first")
    same(MixerFormat.allCases.map(\.model), [.sq, .sq, .cq, .dmix], "SQ-Rack: an SQ in Format"); same(MixerFormat.sqRack.title, "SQ-Rack", "SQ-Rack: by name")
    same(MixerMake.allenHeath.formats, [.sq, .sqRack, .cq], "make: Allen & Heath profiles")
    same(MixerMake.violetAudio.formats, [.dmix], "make: Violet Audio profiles")
    check(MixerFormat.allCases.allSatisfy { $0.make.formats.contains($0) }, "make: every format belongs to its make")
}

do {    // Buttons and Knobs: what SELECT, the knobs and REC do, and spilling a channel's sends
    let r = Rig(); r.up()
    var asked: [Channel] = [], soloed: [Channel] = []
    r.c.toSelect = { c, _ in asked.append(c); return true }
    r.c.toSolo = { c, _ in soloed.append(c); return true }
    func knob(_ i: Int, hold: TimeInterval = 0.1) { r.c.handle(.knobPress(i, true)); r.run(hold); r.c.handle(.knobPress(i, false)) }
    func sel(_ i: Int, hold: TimeInterval = 0.1) { r.c.handle(.select(i, true)); r.run(hold); r.c.handle(.select(i, false)) }
    func tops() -> [String] { r.c.views().map(\.top) }
    for g in Gesture.all { same(r.c.layout.job(g, on: .sq), MixerModel.sq.standardJob(g), "jobs: \(g.key) does what it always did") }
    same(Gesture(key: "knob hold"), Gesture(.knob, held: true), "jobs: saved by name"); same(Gesture(key: "mute press"), nil, "jobs: MUTE always mutes")
    check(!MixerModel.cq.jobs.contains(.select) && MixerModel.sq.jobs.contains(.select), "jobs: only an SQ can be told to select")
    var l = r.c.layout; l.jobs = ["select press": "select", "knob press": "dance", "fader hold": "spill", "rec hold": "spill"]
    same(l.repaired(for: .sq).jobs, ["select press": "select", "rec hold": "spill"], "jobs: a file can't name a button or job that doesn't exist")
    l.jobs = ["select press": "select"]; same(l.job(Gesture(.select, held: false), on: .cq), .sends, "jobs: what a CQ can't do is its standard there")
    l.jobs = ["knob press": "spill"]
    if let d = try? JSONEncoder().encode(l), let back = try? JSONDecoder().decode(Layout.self, from: d) { same(back.jobs, l.jobs, "jobs: saved and read back") } else { check(false, "jobs: saved and read back") }
    same(l.restored(for: .sq).jobs, l.jobs, "jobs: kept when the standard layers come back")
    same(r.c.layout.gesture(doing: .layer, on: .sq)?.menuTitle, "REC Buttons", "jobs: the Layer menu says REC")
    same(r.c.layout.gesture(doing: .sends, on: .sq)?.menuTitle, "Hold SELECT", "jobs: Faders Control says hold SELECT")

    // A knob press spills the strip's channel: each strip is its send to that strip's bus.
    r.c.layout.jobs = ["knob press": "spill"]; r.run(0.5); asked = []
    knob(0); same(r.c.spilled, .input(1), "spill: a knob press spills input 1"); same(said(r.c), "Ip 1 sends on faders", "spill: and says so")
    same(asked, [.input(1)], "spill: and selects it on the SQ, as its Sel key would")
    same(tops(), (1...8).map { "Aux \($0)" }, "spill: the strips are the 8 sends buses, LR's strip too")
    same((0..<8).map { r.c.target($0)?.level }, (1...8).map { Channel.input(1).send(to: .aux($0)) }, "spill: input 1's send to each")
    r.run(3); same(r.c.views()[1].bottom, r.db(Channel.input(1).send(to: .aux(2)) ?? P("00 00")) == 0 ? "0.0dB" : "-20.0dB", "spill: each shows its send level")
    r.sets = []; r.c.handle(.touch(1, true)); r.c.handle(.fader(1, 12000)); r.c.handle(.touch(1, false))
    same(r.sets.last?.0, Channel.input(1).send(to: .aux(2)), "spill: fader 2 moves input 1's send to aux 2")
    r.run(1); r.sets = []; r.c.handle(.knob(0, 3)); same(r.sets.last?.0, Channel.input(1).pan(to: .aux(1)), "spill: knob 1 pans that send")
    r.run(2); r.sets = []; r.c.handle(.mute(2, true)); same(r.sets.count, 0, "spill: MUTE does nothing, so nobody's mix is cut")
    same(said(r.c), "MUTE does nothing while sends are spilled", "spill: and says so"); r.run(3)
    r.c.handle(.solo(3, true)); same(soloed.last, .aux(4), "spill: SOLO 4 listens to aux 4")
    knob(5); check(r.c.spilled == nil && tops().first == "Ip 1", "spill: again goes back to the main mix"); same(said(r.c), "Main mix", "spill: and says so"); r.run(3)
    knob(7); check(r.c.spilled == nil && said(r.c) == "LR has no sends", "spill: LR has no sends"); r.run(3)
    r.c.handle(.knobPress(2, true)); r.c.handle(.knob(2, 1)); r.c.handle(.knobPress(2, false)); same(r.c.spilled, nil, "spill: turning a knob while it's down isn't a press"); r.run(2)
    knob(0, hold: 0.6); check(r.c.spilled == nil && said(r.c) == "No answer from the SQ for Ip 1", "spill: holding the knob still opens the channel"); r.run(3)
    r.hold(2); same(r.c.bus, .aux(3), "spill: from aux 3's sends"); knob(1); check(r.c.bus == nil && r.c.spilled == .input(2), "spill: input 2 instead")
    r.c.handle(.rec(1, true)); check(r.c.spilled == nil && r.c.layer == 1, "spill: picking a layer goes back")
    r.c.handle(.rec(0, true)); r.c.show(spill: .input(3)); same(r.c.spilled, .input(3), "spill: from the menu, for the channel selected"); r.c.show(bus: nil); same(r.c.spilled, nil, "spill: Main Mix ends it")
    let buses = r.c.layout.buses; r.c.layout.buses = Array(repeating: "", count: 8); r.run(3)
    knob(0); check(r.c.spilled == nil && said(r.c) == "No buses are set under Sends bus", "spill: says when no strip has a bus"); r.c.layout.buses = buses; r.run(3)
    r.c.layout.buses[1] = "fxs1"; knob(0); same(r.c.target(1)?.level, Channel.input(1).send(to: .fx(1)), "spill: an FX send too"); same(r.c.target(1)?.pan, nil, "spill: which has no pan")
    knob(0); r.c.layout.buses = buses; r.run(3)

    // Holding SELECT spills; a knob press puts its bus's sends on the faders.
    r.c.layout.jobs = ["select hold": "spill", "knob press": "sends"]; r.run(0.5); asked = []
    sel(1, hold: 0.6); same(r.c.spilled, .input(2), "jobs: holding SELECT 2 spills input 2")
    knob(4); check(r.c.bus == .aux(5) && r.c.spilled == nil, "jobs: knob 5 puts aux 5's sends on the faders")
    sel(0); same(asked.last, .input(1), "jobs: a short SELECT still selects"); knob(4); same(r.c.bus, nil, "jobs: knob 5 again, the main mix")
    same(r.c.hint(.select, 1), "Click: Select channel. Hold: Spill channel's sends.", "jobs: what the screen's SELECT says")
    same(r.c.hint(.knob, 4), "Click: Sends to Aux 5 on the faders. Hold: Open channel settings.", "jobs: and its knob")
    same(r.c.layout.gesture(doing: .sends, on: .sq)?.menuTitle, "Knob Presses", "jobs: Faders Control says knobs now")

    // A press waits to be let go only when holding does something too.
    r.c.layout.jobs = [:]; r.run(0.5)
    r.c.handle(.rec(2, true)); same(r.c.layer, 2, "jobs: REC picks the layer as it goes down"); r.c.handle(.rec(2, false)); r.run(3)
    r.c.layout.jobs = ["rec hold": "spill"]; r.run(0.5)
    r.c.handle(.rec(3, true)); same(r.c.layer, 2, "jobs: with a job for holding it, not yet"); r.c.handle(.rec(3, false)); same(r.c.layer, 3, "jobs: but when it's let go"); r.run(3)
    r.c.layout.jobs = ["rec press": "nothing"]; r.run(0.5)
    r.c.handle(.rec(0, true)); same(r.c.layer, 3, "jobs: REC can do nothing"); same(r.c.views().map(\.rec), Array(repeating: false, count: 8), "jobs: and its lights stay off")
    same(r.c.recTag(0), "", "jobs: with nothing under it on the screen"); same(r.c.layout.gesture(doing: .layer, on: .sq), nil, "jobs: nothing picks the layer then")
    r.c.layout.jobs = [:]
}

do {    // a CQ
    let r = Rig(law: .audio, .cq)
    r.c.surfaceConnected(); check(said(r.c).hasPrefix("Waiting for the CQ"), "names the CQ")
    r.c.mixerConnected(); r.run(0.5)
    same(r.sets.count, 0, "CQ: connecting sends nothing")
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 0x62 << 7)); r.c.handle(.touch(0, false))
    check(r.sets.last.map { $0 == (P("40 00"), 0x62 << 7) } ?? false, "CQ: fader 1 to 0 dB")
    r.run(1); r.sets = []
    r.c.handle(.knob(0, 5)); r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false))
    same(r.sets.last?.1, 0x2000, "CQ: pan centre is 40 00")
    r.run(1)
    // A linear-looking number must not switch the CQ to linear: 0 dB there is +6 on audio taper.
    r.change(P("40 00"), 0x76 << 7 | 0x5C); same(r.c.law, .audio, "CQ: stays on audio taper")
    r.c.handle(.rec(3, true)); r.run(0.5); r.sets = []
    same(r.c.views()[0].top, "FX 1", "CQ: FX layer")
    r.c.handle(.mute(0, true)); same(r.sets.last?.0, P("00 51"), "CQ: FX 1 mute")
    r.run(1); r.c.handle(.select(6, true)); same(r.c.bus, .fx(1), "CQ: SELECT 7 is FX 1, without holding")
    r.run(1); r.c.handle(.select(6, false)); check(r.c.bus == .fx(1) && r.c.views()[6].select, "CQ: and its light is steady")
    r.run(0.5); r.sets = []
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 9000)); r.c.handle(.touch(0, false)); same(r.sets.count, 0, "CQ: FX 1 can't feed itself")
    r.c.handle(.touch(1, true)); r.c.handle(.fader(1, 9000)); r.c.handle(.touch(1, false)); same(r.sets.last?.0, P("4E 08"), "CQ: FX 2 to FX 1")
    r.c.layout.soloPressesSoftKeys = true
    r.c.handle(.solo(3, true)); r.c.handle(.solo(3, false)); same(r.notes.count, 0, "CQ: no SoftKey 4")
    r.c.handle(.solo(2, true)); r.c.handle(.solo(2, false)); same(r.notes, [hex("90 32 7F"), hex("80 32 00")], "CQ: SoftKey 3")
    // switching mixers with a finger down
    r.run(1); r.sets = []; r.c.handle(.touch(0, true))
    r.c.use(.sq, layout: .standard(.sq))
    check(!r.c.mixerOnline && r.c.layer == 0 && r.c.bus == nil && r.c.values.isEmpty, "switching mixers starts clean")
    r.c.handle(.fader(0, 16000)); r.c.mixerConnected(); r.run(0.5); r.c.handle(.fader(0, 12000))
    same(r.sets.count, 0, "a finger left on a fader can't move the other mixer")
}

do {    // before the mixer has answered
    let r = Rig(); r.answers = false
    r.c.surfaceConnected(); r.c.mixerConnected(); r.run(1)
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 16000)); r.c.handle(.mute(0, true)); r.c.handle(.knob(0, 5)); r.c.handle(.touch(0, false))
    same(r.sets.count, 0, "nothing is sent until the mixer has said where it is")
    r.run(6); check(r.c.silentFor > 5, "silence is noticed")
    r.answers = true; r.run(3); same(r.c.silentFor < 1, true, "and forgotten when it answers")
    r.c.mixerDisconnected(); r.surface = []
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 100)); r.c.handle(.touch(0, false)); r.run(1)
    same(r.sets.count, 0, "nothing is sent while disconnected")
    r.mixer[Channel.input(1).level] = Levels.raw(db: 5, law: .linear)
    r.c.mixerConnected(); r.run(0.5)
    same(r.sets.count, 0, "reconnecting sends nothing")
    check(r.motors(0).last ?? 0 > 14000, "faders move to the mixer's levels after reconnecting")
}

do {    // a scene, and a change nobody announced
    let r = Rig(); r.up()
    r.mixer[Channel.input(3).level] = 0
    r.c.mixerSent([0xC0, 0x05]); r.run(0.2)
    same(r.c.views()[2].bottom, "-inf", "a scene change is read back at once")
    r.mixer[Channel.input(4).mute] = 1; r.run(2.5)
    check(r.c.views()[3].mute, "unannounced changes turn up within 2 seconds")
    // the taper setting is switched at the mixer
    r.law = .audio; r.mixer = [:]; r.run(2.5)
    same(r.c.law, .audio, "notices the mixer's taper changing")
}

do {    // solo
    let r = Rig(); r.up()
    let c = r.c.views().indices.compactMap { r.c.target($0)?.channel }
    var sent: [(Channel, Bool)] = [], works = true
    r.c.toSolo = { sent.append(($0, $1)); return works }
    r.c.handle(.solo(1, true)); r.c.handle(.solo(1, false))
    check(sent.count == 1 && sent[0].0 == c[1] && sent[0].1, "SOLO switches solo on, once per press")
    check(r.c.views()[1].solo && !r.c.views()[0].solo, "and lights its own button")
    r.c.handle(.solo(1, true)); r.c.handle(.solo(1, false))
    check(sent.count == 2 && !sent[1].1 && !r.c.views()[1].solo, "a second press switches it off")
    r.c.soloHeard(c[2], true); check(r.c.views()[2].solo, "a solo from another app lights the button")
    r.c.handle(.solo(2, true)); check(sent.count == 3 && !sent[2].1, "and the next press switches that off")
    works = false; r.c.handle(.solo(3, true)); check(!r.c.views()[3].solo, "a solo that couldn't be sent doesn't light")
    works = true; sent = []; r.c.mixerDisconnected(); r.c.handle(.solo(0, true)); same(sent.count, 0, "no solo without a mixer")

    let solo = NativeRequest.solo(place: 0x2C, on: true).bytes
    same(solo, hex("F7 08 15 0C 2C 00 01 00"), "solo: the message that worked on a real SQ-5")
    var f = NativeFramer(.sq), heard: [(Channel, Bool)] = []
    f.feed(solo + hex("F7 08 15 0C 2C 00 00 00 F7 08 15 0C 2C 00 02 00 F7 07 07 0C 2C 00 01 00 F7 08 15 0C 7F 00 01 00")) { if let s = MixerSnapshot.solo($0) { heard.append(s) } }
    check(heard.count == 2 && heard.allSatisfy { $0.0 == .input(45) } && heard.map(\.1) == [true, false], "solo: only real solos of known channels are heard")
}

do {    // one channel's settings on the knobs
    let r = Rig(); r.up()
    var sent: [(MixerControl, Channel, Int)] = [], works = true
    r.c.toSet = { sent.append(($0, $1, $2)); return works }
    // As they were on a real SQ-5's vocal channel
    let vox: [MixerControl: Int] = [.hpf: 1, .hpfFreq: 23142, .gate: 0, .gateThreshold: 23530, .comp: 1, .compThreshold: 31231, .eq: 1,
                                 .lfGain: 32208, .lfFreq: 20698, .lmGain: 31968, .lmFreq: 28727, .hmGain: 32768, .hmFreq: 42798, .hfGain: 32768, .hfFreq: 52016,
                                 .hpfSlope: 1, .gateDepth: 37888, .gateAttack: 12966, .gateHold: 30840, .gateRelease: 31584,
                                 .compRatio: 20, .compAttack: 21823, .compRelease: 31374, .compGain: 32768, .lmWidth: 16, .hmWidth: 16,
                                 .lfWidth: 16, .hfWidth: 16, .lfShape: 0, .hfShape: 0]
    same(Set(vox.keys), Set(MixerControl.list(for: .input(1), on: .sq)), "an input has everything but the graphic EQ")
    let state = ["ip1": vox, "ip2": vox]
    func press(_ i: Int, hold: TimeInterval = 0.1) { r.c.handle(.knobPress(i, true)); r.run(hold); r.c.handle(.knobPress(i, false)) }
    func shown(_ i: Int) -> String { r.c.views()[i].bottom }
    press(0, hold: 0.7); check(r.c.opened == nil, "a channel doesn't open before the mixer has said how it's set")
    r.c.settingsRead(state); r.run(3); r.sets = []
    press(1); check(r.c.opened == nil && r.sets.count == 1, "a short press still centres the pan")
    r.run(2); r.sets = []
    press(0, hold: 0.7); check(r.c.opened == .input(1) && r.sets.count == 0, "holding a knob opens its channel and leaves the pan alone")
    same(r.c.views().map(\.bottom), ["Ip 1   ", "open.  ", "Knob 1:", "turn = ", "pages, ", "press =", "back   ", "       "], "and says how it works, a word or two on each display")
    r.run(3)
    same(r.c.views().map(\.bottom), ["Pg 1/3", "HPF 130", "Gate --", "Comp -6", "LF -2.2", "LM -3.1", "HM    0", "HF    0"], "its settings are on the displays")
    let v = r.c.views()
    check(v[0].ring == 1 && v[1].ring == 5 && v[2].ring == nil && v[6].ring == 6, "what's on is lit, where it's set")
    same(v[0].top, r.c.name(.input(1)), "the strips keep their names")

    r.c.handle(.knob(1, 2)); check(sent.count == 1 && sent[0].0 == .hpfFreq && sent[0].1 == .input(1) && sent[0].2 == 23142 + 768 && r.sets.isEmpty, "knob 2 turns the high-pass, and no pan")
    same(shown(1), "HPF 146", "two semitones up")
    r.c.handle(.knob(2, -1)); same(shown(2), "Gt-36.5", "a gate that's off shows its threshold while it's turned")
    same(sent.last?.2, MixerControl.raw(dB: -36.5), "in steps of half a dB")
    r.run(3); same(shown(2), "Gate --", "and goes back to off")
    press(2); check(sent.last?.0 == .gate && sent.last?.2 == 1, "knob 3 switches the gate on"); same(shown(2), "Gt-36.5", "and its threshold stays up")
    r.c.settingsRead(state); same(shown(2), "Gt-36.1", "an older snapshot doesn't undo what was just switched")
    r.run(2); r.c.settingsRead(state); same(shown(2), "Gate --", "after that the mixer is right")

    r.c.handle(.knob(4, 5)); check(sent.last?.0 == .lfGain, "an EQ knob turns gain"); same(shown(4), "LF +0.5", "shown with its sign")
    press(4); same(shown(4), "LF 90Hz", "a press changes it to frequency")
    r.c.handle(.knob(4, 12)); check(sent.last?.0 == .lfFreq, "and then it turns that"); same(shown(4), "LF180Hz", "an octave up")
    press(4); press(4); same(shown(4), "LF bell", "then come width and shape"); press(4); same(shown(4), "LF +0.5", "and back")
    press(7); same(shown(7), "HF  10k", "kHz"); for _ in 0..<3 { press(7) }
    press(5); press(5); same(shown(5), "LM  0.5", "a second press on a mid band is its width")
    r.c.handle(.knob(5, 2)); check(sent.last?.0 == .lmWidth && sent.last?.2 == 18, "a step per click"); r.c.handle(.knob(5, 99)); same(sent.last?.2, 25, "up to the last one")
    press(5); same(shown(5), "LM -3.1", "and a third is its gain again")

    // The other pages
    r.c.handle(.knob(0, 5)); same(r.c.page, 1, "turning knob 1 goes on one page, however far")
    r.c.handle(.knob(0, 1)); same(r.c.page, 1, "and not two in one flick")
    check(said(r.c) == "Page 2 of 3: high- pass and gate" && sent.last?.0 == .lmWidth, "says which, and sends nothing")
    r.run(3)
    same(r.c.views().map(\.bottom), ["Pg 2/3", "HPF 130", "Slp  12", "Gate --", "Dep  20", "A 150us", "H 150ms", "R 200ms"], "high-pass and gate, as the mixer has them")
    check(r.c.views()[0].ring == 6 && r.c.views()[4].ring == nil, "the gate is off, so its knobs are dark")
    r.c.handle(.knob(2, 1)); check(sent.last?.0 == .hpfSlope && sent.last?.2 == 2, "slope"); same(shown(2), "Slp  18", "in dB an octave")
    r.c.handle(.knob(5, 1)); check(sent.last?.0 == .gateAttack, "gate attack"); same(shown(5), "A 165us", "a tenth longer per click")
    r.c.handle(.knob(6, 99)); same(sent.last?.2, 39912, "hold stops at the end"); same(shown(6), "Hold 5s", "at 5 seconds")
    var quiet = sent.count; press(5); press(5, hold: 0.7); same(sent.count, quiet, "pressing a knob that's only a value does nothing"); check(r.c.opened != nil, "and stays open")
    press(3); check(sent.last?.0 == .gate && sent.last?.2 == 1 && r.c.views()[4].ring != nil, "the gate's switch works here too"); press(3)
    r.c.handle(.knob(0, 1)); r.run(3)
    same(r.c.views().map(\.bottom), ["Pg 3/3", "Comp -6", "Ratio 3", "A 4.6ms", "R 184ms", "Gain  0", "", ""], "the compressor")
    r.c.handle(.knob(2, 1)); check(sent.last?.0 == .compRatio && sent.last?.2 == 21, "ratio"); same(shown(2), "Ra ~3.2", "a step nobody has written down says so")
    quiet = sent.count; r.c.handle(.knob(7, 3)); press(7); same(sent.count, quiet, "knobs with nothing on them do nothing")
    r.c.handle(.knob(0, 1)); same(r.c.page, 2, "there's no page 4")
    r.c.handle(.knob(0, -1)); r.run(0.5); r.c.handle(.knob(0, -1)); same(r.c.page, 0, "and back to the first"); r.run(3); r.c.settingsRead(state); sent = []
    let before = sent.count
    press(5, hold: 0.7); check(sent.count == before + 1 && sent.last?.0 == .eq && sent.last?.2 == 0, "holding an EQ knob switches the EQ off")
    r.run(3); same(r.c.views()[4...7].map(\.bottom), ["LF   --", "LM   --", "HM   --", "HF   --"], "all four bands show it")
    check(r.c.views()[5].ring == nil, "and go dark")
    r.c.handle(.knob(6, 99)); same(sent.last?.2, MixerControl.raw(dB: 15), "stops at the end of its range")
    let end = sent.count; r.c.handle(.knob(6, 3)); same(sent.count, end, "and sends nothing past it")

    r.c.settingHeard(.comp, .input(1), 0); same(shown(3), "Comp --", "a change from another app shows")
    works = false; press(3); same(r.c.settings["ip1"]?[.comp], 0, "what couldn't be sent doesn't change"); works = true
    r.run(2); r.c.handle(.touch(1, true)); check(!shown(1).hasPrefix("HP"), "a touched fader shows its level"); r.c.handle(.touch(1, false))
    press(0); check(r.c.opened == nil, "knob 1 goes back")
    r.run(0.1); r.sets = []; r.c.handle(.knob(0, 3)); same(r.sets.count, 1, "and the knobs are pans again")
    press(0, hold: 0.7); r.c.handle(.rec(1, true)); check(r.c.opened == nil, "changing layer goes back too")
    r.c.handle(.rec(0, true)); r.run(1)
    press(7, hold: 0.7); check(r.c.opened == nil, "LR doesn't open before the mixer has said how it's set")
    r.run(0.5); press(0, hold: 0.7); sent = []; r.c.settingsRead([:]); r.run(2)
    press(1); r.c.handle(.knob(1, 2)); press(5, hold: 0.7); check(sent.isEmpty, "nothing is sent when the mixer's state isn't known")
    r.run(2); same(shown(1), "HPF   ?", "and the display says so")
    r.c.mixerDisconnected(); check(r.c.opened == nil, "losing the mixer closes the channel")

    for (s, value, m) in [(MixerControl.eq, 1, "F7 38 11 1A 2C 00 01 00"), (.gate, 1, "F7 08 0F 0C 2C 00 01 00"), (.comp, 1, "F7 08 13 0C 2C 00 01 00"),
                          (.compThreshold, 0x7A00, "F7 38 13 0E 2C 00 00 7A"), (.hfFreq, 0xCB30, "F7 38 11 17 2C 00 30 CB"),
                          (.compRatio, 40, "F7 13 13 0F 2C 00 28 00"), (.gateHold, 24832, "F7 0F 0F 12 2C 00 00 61"), (.hpfSlope, 3, "F7 0E 0E 0E 2C 00 03 00")] {
        same(bytes(s, .sq, 0x2C, value), hex(m), "\(s.name): its message")
        let f = NativeFrame(kind: 0xF7, body: Array(hex(m).dropFirst())), h = MixerSnapshot.changed(f, on: .sq)
        check(h?.0 == s && h?.1 == .input(45) && h?.2 == value && MixerSnapshot.solo(f) == nil, "\(s.name): heard from another app")
    }
    for (m, c) in [(MixerModel.sq, Channel.input(1)), (.sq, .lr), (.cq, .input(1)), (.cq, .aux(1)), (.cq, .lr)] {
        let all = MixerControl.list(for: c, on: m), spots = all.compactMap { $0.spot(for: c, on: m) }
        same(spots.count, all.count, "\(m) \(c): every control has a place")
        same(Set(spots.map { Array($0.code.dropFirst()) + [$0.index] }).count, all.count, "\(m) \(c): no two controls share a message")
        same(Set(zip(all, spots).flatMap { s, p in (0..<s.size).map { p.offset + $0 } }).count, all.map(\.size).reduce(0, +), "\(m) \(c): or a byte")
    }
    // What the mixer stores for its own default settings
    same([0x5396, 0x4797, 0x6811, 0xA72E, 0xCB30].map { MixerControl.lfFreq.text($0) }, ["100", "63", "220", "2.5k", "10k"], "the SQ's frequencies")
    same([0x6200, 0x7A00, 0x8000].map { MixerControl.gateThreshold.text($0) }, ["-30", "-6", "0"], "and levels")
    // The lowest and highest MixPad sends, against Allen & Heath's published ranges
    func ends(_ s: MixerControl) -> [String] { [s.words(s.range.lowerBound), s.words(s.range.upperBound)] }
    same(ends(.gateAttack), ["50us", "300ms"], "gate attack's range"); same(ends(.gateHold), ["10ms", "5s"], "hold's"); same(ends(.gateRelease), ["10ms", "1s"], "release's")
    same(ends(.compAttack), ["30us", "300ms"], "compressor attack's"); same(ends(.compRelease), ["50ms", "2s"], "release's")
    same(ends(.compRatio), ["1:1", "inf:1"], "ratio's"); same(ends(.compGain), ["0 dB", "18 dB"], "make-up's"); same(ends(.gateDepth), ["0 dB", "60 dB"], "depth's")
    // As MixPad's screen showed them
    same([1, 16, 25].map { MixerControl.lmWidth.text($0) }, ["1.5", "0.5", "1/9"], "EQ width in octaves")
    same([MixerControl.lmFreq.words(28284), MixerControl.lmGain.words(33922), MixerControl.hpfFreq.words(21402), MixerControl.hmFreq.words(42785)], ["282 Hz", "+4.5 dB", "100 Hz", "2.5kHz"], "frequency and gain")
    same(Set(MixerControl.lmWidth.range.map { MixerControl.lmWidth.text($0) }).count, 25, "a name for every width step")
    same(ends(.hpfSlope), ["12 dB/octave", "24 dB/octave"], "slope's")
    check(zip(0..<40, 1...40).allSatisfy { a, b in
        func n(_ v: Int) -> Double { Double(MixerControl.compRatio.text(v).replacingOccurrences(of: "~", with: "")) ?? .infinity }
        return n(a) < n(b) }, "each ratio step is more than the last")
    check(MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex("13 13 0F 2C 00 29 00")), on: .sq) == nil, "a ratio step that doesn't exist is ignored")
    for s in MixerControl.allCases {
        let r = s.range
        check(r.lowerBound >= 0 && r.upperBound <= 0xFFFF && s.turned(r.lowerBound, by: -9) == r.lowerBound && s.turned(r.upperBound, by: 9) == r.upperBound, "\(s.name): stays in range")
        check(stride(from: r.lowerBound, through: r.upperBound, by: 37).allSatisfy { s.text($0).count <= 5 }, "\(s.name): fits the display")
    }
}

do {    // an aux or LR on the knobs
    let r = Rig(); r.up()
    var sent: [(MixerControl, Channel, Int)] = []
    r.c.toSet = { sent.append(($0, $1, $2)); return true }
    var lr: [MixerControl: Int] = [.comp: 0, .compThreshold: 0x7A00, .compRatio: 20, .compAttack: 21823, .compRelease: 31374, .compGain: 32768, .eq: 1,
                                .lfGain: 32768, .lfFreq: 18327, .lfWidth: 16, .lfShape: 0, .lmGain: 32768, .lmFreq: 26641, .lmWidth: 16,
                                .hmGain: 32768, .hmFreq: 42798, .hmWidth: 16, .hfGain: 32768, .hfFreq: 52016, .hfWidth: 16, .hfShape: 0, .geq: 1]
    for s in MixerControl.graphic { lr[s] = 0x8000 }
    lr[.g31] = 32806; lr[.g3k1] = MixerControl.raw(dB: -11.4)
    same(Set(lr.keys), Set(MixerControl.list(for: .lr, on: .sq)), "LR has everything but a high-pass and gate")
    var limiter = lr; limiter[.comp] = 1; limiter[.compThreshold] = MixerControl.raw(dB: -1); limiter[.compRatio] = 40
    r.c.settingsRead(["lr": lr, "aux1": limiter])
    func press(_ i: Int, hold: TimeInterval = 0.1) { r.c.handle(.knobPress(i, true)); r.run(hold); r.c.handle(.knobPress(i, false)) }
    func bottoms() -> [String] { r.c.views().map(\.bottom) }
    func next() { r.c.handle(.knob(0, 1)); r.run(3) }
    r.run(1); press(7, hold: 0.7); check(r.c.opened == .lr, "holding LR's knob opens it"); r.run(3); r.sets = []
    same(bottoms(), ["Pg 1/6", "GEQ  on", "", "Comp --", "LF    0", "LM    0", "HM    0", "HF    0"], "LR's main settings")
    press(1); check(sent.last?.0 == .geq && sent.last?.1 == .lr && sent.last?.2 == 0, "knob 2 switches the graphic EQ"); same(bottoms()[1], "GEQ off", "and says so")
    check(r.c.views()[1].ring == nil, "dark when off"); press(1)
    var quiet = sent.count; r.c.handle(.knob(1, 3)); press(2); r.c.handle(.knob(2, 3)); same(sent.count, quiet, "a switch doesn't turn, and knob 3 does nothing here")
    press(4); press(4); same(bottoms()[4], "LF  0.5", "LF has a width"); press(4); same(bottoms()[4], "LF bell", "and a shape")
    r.c.handle(.knob(4, 1)); check(sent.last?.0 == .lfShape && sent.last?.2 == 6, "a click is the next shape"); same(bottoms()[4], "LFshelf", "shelf")
    r.c.handle(.knob(4, 9)); same(sent.last?.2, 11, "the last is a high-pass")
    for _ in 0..<3 { press(4) }; same(bottoms()[4], "LF   --", "which has no width"); quiet = sent.count
    r.c.handle(.knob(4, 2)); check(sent.count == quiet && said(r.c) == "Only a bell has a width: press for shape", "so turning it sends nothing and says why"); press(4)
    r.c.handle(.knob(4, -9)); same(sent.last?.2, 0, "and back to a bell")
    next(); same(Array(bottoms().prefix(6)), ["Pg 2/6", "Comp --", "Ratio 3", "A 4.6ms", "R 184ms", "Gain  0"], "LR's compressor")
    press(1); check(sent.last?.0 == .comp && sent.last?.2 == 1, "which can be switched"); press(1)
    r.c.handle(.knob(0, 1)); check(said(r.c) == "Page 3 of 6: graphic EQ, 31 to 125", "then the graphic EQ"); r.run(3)
    same(bottoms(), ["Pg 3/6", "31 +0.1", "40    0", "50    0", "63    0", "80    0", "100   0", "125   0"], "its first seven bands")
    r.c.handle(.knob(7, -3)); check(sent.last?.0 == .g125 && sent.last?.2 == MixerControl.raw(dB: -3), "a whole dB per click"); same(bottoms()[7], "125  -3", "shown")
    r.c.handle(.knob(7, -99)); same(sent.last?.2, 29696, "down to -12"); same(bottoms()[7], "125 -12", "which still fits")
    quiet = sent.count; press(7); press(7, hold: 0.7); same(sent.count, quiet, "pressing a band does nothing, so a cut can't be undone by accident")
    next(); next(); same(bottoms()[7], "3k1 -11", "a setting between steps is rounded"); next()
    same(bottoms(), ["Pg 6/6", "4k    0", "5k    0", "6k3   0", "8k    0", "10k   0", "12k   0", "16k   0"], "and the last")
    check(r.c.views()[0].ring == 11 && r.c.views()[1].ring == 6, "page 6 of 6, and flat is in the middle")
    r.c.handle(.knob(0, 1)); same(r.c.page, 5, "there's no page 7")
    press(0); check(r.c.opened == nil && r.sets.isEmpty, "and back, without touching a pan")

    r.hold(0); r.run(2); press(7, hold: 0.7); check(r.c.opened == .aux(1), "with sends on the faders, the LR strip's knob opens that aux"); r.run(3); r.sets = []
    same(bottoms()[3], "Comp -1", "its limiter shows"); quiet = sent.count
    press(3); check(said(r.c) == "Aux comp locked: may limit in-ears", "says why it won't change"); r.c.handle(.knob(3, 4))
    next(); for i in 1...5 { press(i); r.c.handle(.knob(i, 2)) }
    same(sent.count, quiet, "nothing about an aux's compressor is ever sent"); r.run(3)
    same(Array(bottoms()[1...2]), ["Comp -1", "Rat inf"], "and it still shows what the mixer has")
    next(); r.c.handle(.knob(1, -2)); check(sent.last?.0 == .g31 && sent.last?.1 == .aux(1), "its graphic EQ does change"); press(0)
    r.hold(0); r.c.handle(.rec(5, true)); r.run(1); press(0, hold: 0.7); check(r.c.opened == nil, "an FX return can't be opened")

    same(bytes(.g16k, .sq, 0x5F, 0x7F00), hex("F7 12 12 0E 5F 1B 00 7F"), "a graphic EQ band's message")
    func heard(_ m: String) -> (MixerControl, Channel, Int)? { MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex(m)), on: .sq) }
    check(heard("12 12 0E 5F 1B 00 7F").map { $0.0 == .g16k && $0.1 == .aux(8) && $0.2 == 0x7F00 } == true, "heard from MixPad")
    check(heard("12 12 0E 5F 1C 00 7F") == nil && heard("12 12 0E 2C 00 00 7F") == nil && heard("0F 0F 0C 68 00 01 00") == nil, "a band, or a channel, that doesn't have it is ignored")
    check(heard("11 11 0F 68 00 05 00") == nil && heard("11 11 0F 68 00 06 00")?.0 == .lfShape, "so is a shape nobody has seen")
    same(MixerControl.graphic.map(\.label).joined(separator: " "), "31 40 50 63 80 100 125 160 200 250 315 400 500 630 800 1k 1k2 1k6 2k 2k5 3k1 4k 5k 6k3 8k 10k 12k 16k", "28 bands")
    same([MixerControl.g31.spot(for: .lr, on: .sq)?.offset, MixerControl.g16k.spot(for: .lr, on: .sq)?.offset], [176, 230], "where they are")
    same([MixerControl.geq, .eq, .g1k, .lfShape].map { $0.locked(on: .aux(1)) } + [MixerControl.compRatio.locked(on: .lr), MixerControl.compGain.locked(on: .aux(3))], [false, false, false, false, false, true], "only an aux's compressor is locked")
}

do {    // a CQ's own protocol, and an input of it on the knobs
    var h = NativeHandshake(.cq)
    same([0x02, 0x00, 0x15, 0x02, 0x04, 0x0D, 0x0D].map { h.heard(.init(kind: $0, body: [1, 0])) }, [[], [.ack], [], [.changes, .join], [], [.stillHere], []], "CQ: handshake order")
    check(h.isDone && !h.isRefused, "CQ: it's in")
    h = NativeHandshake(.cq)
    for (k, b) in [(0x00, [0, 0]), (0x02, [5]), (0x0D, [0, 0])] as [(UInt8, [UInt8])] { if k == 0x0D { same(h.heard(.init(kind: k, body: b)), [], "CQ: a refusal gets no answer") } else { _ = h.heard(.init(kind: k, body: b)) } }
    check(h.isRefused && !h.isDone, "CQ: refused")
    same(NativeRequest.join.bytes, hex("7F 0C 02 00 00 00 02 00"), "CQ: asks to join as MixPad does")
    check(NativeRequest.changes.bytes.prefix(6) == ArraySlice(hex("7F 0B 00 20 00 00")) && NativeRequest.changes.bytes.count == 8198 && NativeRequest.changes.bytes.dropFirst(6).allSatisfy { $0 == 0xFF }, "CQ: and for every change")
    same(NativeRequest.alive.bytes, hex("7F 05 00 00 00 00"), "CQ: still here")
    for step in [1, 5, 40] {
        let stream = hex("F7 12 00 23 00 00 00 00 AA F7 13 00 16 00 00 00 00 BB F7 12 00 24 00 00 01 00 7F 05 00 00 00 00")
        var f = NativeFramer(.cq), got: [Int] = []
        for i in stride(from: 0, to: stream.count, by: step) { f.feed(Array(stream[i..<min(i + step, stream.count)])) { got.append($0.body.count) } }
        check(got == [8, 8, 7, 0] && !f.broken, "CQ: the two longer messages, in pieces of \(step)")
    }

    // Channel 8 as CQ MixPad left it on a real CQ-18T on 2026-12-13
    let sent: [(String, MixerControl, Int)] = [
        ("0C 0C 0C 07 00 01 00", .hpf, 1), ("0C 0C 0D 07 00 62 A1", .hpfFreq, 41314), ("0D 0D 0C 07 00 01 00", .gate, 1), ("0D 0D 0E 07 00 00 92", .gateThreshold, 37376),
        ("0D 0D 0F 07 00 00 BC", .gateDepth, 48128), ("0D 0D 10 07 00 79 7F", .gateAttack, 32633), ("0D 0D 11 07 00 A3 8B", .gateRelease, 35747), ("0D 0D 12 07 00 E8 9B", .gateHold, 39912),
        ("10 10 0C 07 00 01 00", .comp, 1), ("10 10 0E 07 00 00 92", .compThreshold, 37376), ("10 10 0F 07 00 28 00", .compRatio, 40), ("10 10 10 07 00 00 80", .compGain, 32768),
        ("10 10 11 07 00 61 22", .compAttack, 8801), ("10 10 12 07 00 5C 6D", .compRelease, 27996),
        ("0F 0F 10 07 00 01 00", .eq, 1), ("0F 0F 0F 07 00 0B 00", .lfShape, 11), ("0F 0F 0F 07 03 0A 00", .hfShape, 10),     // and on the iPad, later
        ("0F 0F 0C 07 01 00 71", .lmGain, 28928), ("0F 0F 0D 07 01 CB 29", .lmFreq, 10699), ("0F 0F 0E 07 01 01 00", .lmWidth, 1)]
    var b = [UInt8](repeating: 0, count: MixerModel.cq.map.size)
    b.replaceSubrange((0x180 + 7 * 280 + 100)..<(0x180 + 7 * 280 + 136), with: hex("62 A1 01 01 79 7F A3 8B E8 9B 00 92 00 BC 00 00 00 00 00 00 00 00 00 00 00 00 00 00 97 41 0B 00 00 01 00 00"))
    b.replaceSubrange((0x180 + 7 * 280 + 136)..<(0x180 + 7 * 280 + 160), with: hex("00 80 97 47 10 0B 00 71 CB 29 01 00 00 80 2E A7 10 00 00 80 30 CB 10 0A")); b[0x180 + 7 * 280 + 185] = 1
    // Main's lowest-but-one band, moved on the iPad
    b.replaceSubrange((0x180 + 0x38 * 280 + 144)..<(0x180 + 0x38 * 280 + 146), with: hex("53 72")); b[0x180 + 0x38 * 280 + 226] = 1
    b.replaceSubrange((0x180 + 7 * 280 + 188)..<(0x180 + 7 * 280 + 197), with: hex("61 22 5C 6D 00 92 00 80 28")); b[0x180 + 7 * 280 + 226] = 1
    b.replaceSubrange((0x180 + 0x1C * 280)..<(0x180 + 0x1C * 280 + 3), with: Array("USB".utf8)); b.replaceSubrange((0x180 + 16)..<(0x180 + 21), with: hex("05 00 00 00 01"))
    for (i, c) in [(1, 1), (2, 2), (3, 3), (4, 4), (5, 6), (6, 7)] as [(Int, UInt8)] { b[0x180 + i * 280 + 16] = c; b[0x180 + i * 280 + 20] = 1 }
    b[0x180 + 7 * 280 + 16] = 5                                 // not picked (+20 == 0)
    b[0x180 + 279] = 0x82; b[0x180 + 280 + 279] = 0x80; b[0x728C + 1] = 0x7D
    check(MixerSnapshot(b, from: .sq) == nil && MixerSnapshot(Array(b.dropLast()), from: .cq) == nil, "CQ: another size is refused")
    if let s = MixerSnapshot(b, from: .cq) {
        for (m, control, v) in sent {
            same(s.value(control, .input(8)), v, "CQ: \(control.name) is where MixPad's change went")
            same(bytes(control, .cq, 7, v), hex("F7 " + m), "CQ: \(control.name): its message")
            let heard = MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: [0x3F] + hex(m).dropFirst()), on: .cq)
            check(heard?.0 == control && heard?.1 == .input(8) && heard?.2 == v, "CQ: \(control.name): heard from its own screen")
        }
        same([.lfFreq, .hmFreq, .hfFreq].map { (c: MixerControl) in s.value(c, .input(8)).map(c.text) }, ["63", "2.5k", "10k"], "CQ: the other bands start as an SQ's do")
        same(s.labels, ["usb": .init(name: "USB", colour: nil), "ip1": .init(name: "", colour: 4), "ip2": .init(name: "", colour: 1),
                        "ip3": .init(name: "", colour: 3), "ip4": .init(name: "", colour: 3), "ip5": .init(name: "", colour: 2),
                        "ip6": .init(name: "", colour: 5)], "CQ: all 6 colours mapped, with unknown and unpicked left out")
        for (m, control, v) in [("28 28 0D 38 01 53 72", .lmFreq, 29267), ("10 10 0C 38 00 01 00", .comp, 1)] as [(String, MixerControl, Int)] {
            same(s.value(control, .lr), v, "CQ: LR's \(control.name) is where the iPad's change went"); same(bytes(control, .cq, 0x38, v), hex("F7 " + m), "CQ: its message")
            check(MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex(m)), on: .cq).map { $0.0 == control && $0.1 == .lr && $0.2 == v } == true, "CQ: heard")
        }
        same(bytes(.eq, .cq, 0x30, 0), hex("F7 28 28 16 30 00 00 00"), "CQ: an output's EQ switch")
        check(s.muted(0) && !s.muted(1) && s.db(0x38) == -3 && s.db(0) == Levels.minusInfinity, "CQ: mutes and levels")
        same(s.settings.count, 23, "CQ: settings for its 16 inputs, 6 outputs and LR"); same(s.settings["ip8"]?.count, 29, "CQ: all of them")
    } else { check(false, "CQ: its size is right") }
    check(MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex("3F 06 0E 07 10 00 80")), on: .cq) == nil, "CQ: a fader isn't a setting")
    check(MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex("0C 0C 0C 1C 00 01 00")), on: .cq) == nil && MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex("0F 0F 0C 38 00 00 80")), on: .cq) == nil && MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: hex("0F 0F 0C 07 04 00 80")), on: .cq) == nil, "CQ: nor is a channel or band that can't be opened")
    for m in MixerModel.allCases { same(m.channels.compactMap(m.place).count, Set(m.channels.compactMap(m.place)).count, "\(m): no two channels share a place") }

    let r = Rig(law: .audio, .cq); r.up()
    var set: [(MixerControl, Channel, Int)] = []
    r.c.toSet = { set.append(($0, $1, $2)); return true }
    func bottoms() -> [String] { r.c.views().map(\.bottom) }
    func press(_ i: Int, hold: TimeInterval = 0.1) { r.c.handle(.knobPress(i, true)); r.run(hold); r.c.handle(.knobPress(i, false)) }
    press(0, hold: 0.7); check(r.c.opened == nil && said(r.c) == "No answer from the CQ for Ip 1", "CQ: nothing opens before its settings are read"); r.run(3)
    var state = Dictionary(uniqueKeysWithValues: MixerControl.list(for: .input(1), on: .cq).map { ($0, $0.range.lowerBound) })
    for (c, v) in [(.hpf, 1), (.hpfFreq, 0x5396), (.gateThreshold, 0x6200), (.compThreshold, 0x7A00), (.lfGain, 0x8000), (.lfFreq, 0x4797), (.lfWidth, 16), (.eq, 1)] as [(MixerControl, Int)] { state[c] = v }
    r.c.settingsRead(["ip1": state, "lr": state.filter { MixerControl.list(for: .lr, on: .cq).contains($0.key) }, "aux1": state]); press(0, hold: 0.7); check(r.c.opened == .input(1), "CQ: holding the knob opens an input"); r.run(3)
    same(Array(bottoms().prefix(5)), ["Pg 1/3", "HPF 100", "Gate --", "Comp --", "LF    0"], "CQ: its settings")
    press(4); same(bottoms()[4], "LF 63Hz", "CQ: a press moves on to frequency"); press(4); same(bottoms()[4], "LF ~0.5".replacingOccurrences(of: "~", with: " "), "CQ: then width")
    press(4); same(bottoms()[4], "LF bell", "CQ: then shape"); press(4); same(bottoms()[4], "LF    0", "CQ: then back to gain"); r.c.handle(.knob(4, -2)); check(set.last?.0 == .lfGain && set.last?.2 == 0x7F00, "CQ: turning it sends")
    press(4, hold: 0.7); check(set.last?.0 == .eq && set.last?.2 == 0, "CQ: holding it switches the EQ"); r.run(3); let n = set.count
    r.c.handle(.knob(0, 1)); r.run(3); same(bottoms()[2], "", "CQ: no slope on page 2"); r.c.handle(.knob(2, 3)); press(2); same(set.count, n, "CQ: so its knob does nothing")
    same(bottoms()[4], "Dep   0", "CQ: the rest of the gate is there")
    press(0); r.run(0.2); press(7, hold: 0.7); check(r.c.opened == .lr, "CQ: LR opens"); r.run(3)
    same(bottoms(), ["Pg 1/2", "", "", "Comp --", "LF    0", "LM  -15", "HM  -15", "HF  -15"], "CQ: LR has a compressor and EQ, and no graphic EQ yet")
    var blinks: Set<Bool> = []; for _ in 0..<24 { r.run(0.05); blinks.insert(r.c.views()[7].select) }
    same(blinks, [true, false], "CQ: its SELECT blinks while it's open")
    r.c.handle(.knob(0, 1)); check(said(r.c) == "Page 2 of 2: compr- essor" && r.c.views()[0].ring == 11, "CQ: on two pages"); r.run(0.5); r.c.handle(.knob(0, 1)); same(r.c.page, 1, "CQ: and no more")
    press(0); r.c.handle(.select(0, true)); r.run(3); press(7, hold: 0.7); check(r.c.opened == .aux(1), "CQ: output 1 opens"); r.run(3)
    let m = set.count; press(3); check(set.count == m && said(r.c) == "Aux comp locked: may limit in-ears", "CQ: its compressor is locked too"); press(0); r.c.handle(.select(0, true))
    r.c.handle(.rec(2, true)); r.run(3); let strip = (0..<8).first { r.c.target($0)?.channel == .usb }
    if let strip { press(strip, hold: 0.7); check(r.c.opened == nil && said(r.c) == "Only inputs 1-16, outputs and LR open", "CQ: USB can't be opened") } else { check(false, "CQ: USB is on layer 3") }

    // CQ solo: UDP 0A bitmask + toggle message
    same(NativeRequest.toggleSolo(place: 0x07).bytes, hex("F7 17 17 0C 07 00 00 00"), "CQ: solo toggle message")
    func soloPacket(_ bytes: [Int: UInt8] = [:]) -> [UInt8] {
        var p: [UInt8] = [0x7F, 0x0A, 92, 0, 0, 0] + Array(repeating: 0, count: 92)
        for (i, v) in bytes { p[6 + i] = v }
        return p
    }
    same(MixerSnapshot.cqSolos(soloPacket()), [], "CQ: empty 0A bitmask")
    same(MixerSnapshot.cqSolos(soloPacket([4: 0x80, 7: 0x40, 10: 0x01])), ["ip8", "bt", "aux1"], "CQ: 0A bitmask matches real CQ-18T (ip8, bt, aux1)")
    check(MixerSnapshot.cqSolos(Array(soloPacket().dropLast())) == nil && MixerSnapshot.cqSolos([0x7F, 0x09, 92, 0, 0, 0] + Array(repeating: 0, count: 92)) == nil, "CQ: wrong 0A size or kind ignored")
    r.c.handle(.rec(0, true)); r.run(0.2)
    var cqSolosSent: [(Channel, Bool)] = []
    r.c.toSolo = { cqSolosSent.append(($0, $1)); return true }
    r.c.solosHeard(["ip2"]); check(r.c.views()[1].solo && !r.c.views()[0].solo, "CQ: live 0A lights already-soloed channel")
    r.c.handle(.solo(0, true)); r.c.handle(.solo(0, false))
    check(cqSolosSent.count == 1 && cqSolosSent[0].0 == .input(1) && cqSolosSent[0].1 && r.c.views()[0].solo, "CQ: pressing SOLO lights it and sends")
    r.c.solosHeard(["ip2"]); check(r.c.views()[0].solo, "CQ: stale 0A in flight doesn't flicker it off")
    r.run(0.3); r.c.solosHeard(["ip2"]); check(!r.c.views()[0].solo && r.c.views()[1].solo, "CQ: after hold, 0A is truth")
    r.c.handle(.solo(1, true)); check(cqSolosSent.count == 2 && !cqSolosSent[1].1 && !r.c.views()[1].solo, "CQ: pressing SOLO on an active channel switches it off")
    r.c.solosHeard(["ip2"]); check(!r.c.views()[1].solo, "CQ: stale 0A doesn't flicker it back on")
    r.run(0.3); r.c.solosHeard([]); check(!r.c.views()[1].solo, "CQ: off confirmed")
    r.c.solosHeard(["ip1"]); r.c.clearSolos(); check(!r.c.views()[0].solo, "CQ: clearSolos puts lights out")
}

do {    // SoftKeys
    let r = Rig(); r.up()
    r.c.handle(.solo(0, true)); r.c.handle(.solo(0, false)); same(r.notes.count, 0, "SOLO presses no SoftKey by default")
    r.c.layout.soloPressesSoftKeys = true
    r.c.handle(.solo(1, true)); r.c.handle(.solo(1, false))
    same(r.notes, [hex("90 31 7F"), hex("80 31 00")], "SOLO 2 presses SoftKey 2")
    r.c.handle(.solo(1, true)); r.c.surfaceDisconnected(); same(r.notes.last, hex("80 31 00"), "unplugging lets go of a held SoftKey")
}

do {    // painting
    let r = Rig(); r.c.surfaceConnected(); r.c.mixerConnected(); r.run(0.5)
    r.surface = []; r.run(10)
    same(r.surface.count, 0, "nothing is sent to the Extender when nothing changes")
    r.c.repaintAll(); check(r.surface.count > 50, "resend sends everything")
    check(r.surface.allSatisfy { $0.1.dropFirst().dropLast($0.1[0] == 0xF0 ? 1 : 0).allSatisfy { $0 < 0x80 } }, "all data bytes are 7-bit")
}

do {    // layout file
    let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()).appendingPathComponent("ms-test-\(UUID().uuidString)")
    let f = dir.appendingPathComponent("layout.json")
    var l = Layout.standard(.sq)
    l.labels["ip1"] = .init(name: "Vox", colour: 1)
    do {
        same(try LayoutStore.load(.sq, from: f), .standard(.sq), "no file gives the standard layout")
        try LayoutStore.save(l, .sq, to: f); same(try LayoutStore.load(.sq, from: f), l, "layout saved and loaded")
        same(l.typedName(.input(1)), "Vox", "name"); same(l.pickedColour(.input(1)), 1, "colour"); same(l.typedName(.input(2)), nil, "no name typed")
        try Data("{oops".utf8).write(to: f)
        do { _ = try LayoutStore.load(.sq, from: f); check(false, "a damaged layout is reported") }
        catch { same((error as? AppError)?.code, .layoutUnreadable, "a damaged layout is reported") }
        LayoutStore.setAside(.sq, f)
        check(FileManager.default.fileExists(atPath: dir.appendingPathComponent("layout.unreadable.json").path), "and kept")
    } catch { check(false, "layout file: \(error)") }
    try? FileManager.default.removeItem(at: dir)
    let short = Layout(layers: [.init(name: "x", strips: ["ip1", "nope"])], buses: ["aux1", "zzz"]).repaired(for: .sq)
    check(short.layers.count == 8 && short.layers.allSatisfy { $0.strips.count == 8 } && short.layers[0].strips[1] == "" && short.buses.count == 8 && short.buses[1] == "", "a short layout is filled in")
    for m in MixerModel.allCases {
        let l7 = Layout.standard(m, keepLROnStrip8: true), l8 = Layout.standard(m, keepLROnStrip8: false)
        same(l7.repaired(for: m), l7, "\(m) 7-bank standard layout valid")
        same(l8.repaired(for: m), l8, "\(m) 8-bank standard layout valid")
        check(l7.hasStandardLayers(for: m) && l8.hasStandardLayers(for: m), "\(m) standard layouts recognized")
        same(l7.layers[0].strips.last, "lr", "\(m) 7-bank layer 1 ends with LR")
        same(l8.layers[0].strips.last, "ip8", "\(m) 8-bank layer 1 ends with Ip 8")
        same(l8.layers[1].strips.first, "ip9", "\(m) 8-bank layer 2 starts with Ip 9")
        var locked = l8.withKeepLROnStrip8(true, for: m, rebank: false)
        same(locked.channel(layer: 0, strip: 7, on: m), .lr, "\(m) keepLR locks strip 8 to LR without erasing")
        locked.keepLROnStrip8 = false
        same(locked.channel(layer: 0, strip: 7, on: m), .input(8), "\(m) unlocking restores stored strip 8")
        var labeled = l7; labeled.labels["ip1"] = .init(name: "Kick", colour: 2); labeled.soloPressesSoftKeys = true
        let rebanked = labeled.withKeepLROnStrip8(false, for: m, rebank: true)
        same(rebanked.layers, l8.layers, "\(m) rebank switches to 8-channel banks")
        same(rebanked.labels, labeled.labels, "\(m) rebank keeps labels")
        same(rebanked.soloPressesSoftKeys, true, "\(m) rebank keeps SoftKeys setting")
    }
    do {
        let legacy7 = try JSONEncoder().encode(Layout.standard(.sq, keepLROnStrip8: true))
        var dict7 = try JSONSerialization.jsonObject(with: legacy7) as? [String: Any] ?? [:]
        dict7.removeValue(forKey: "keepLROnStrip8")
        let decoded7 = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: dict7))
        same(decoded7.keepLROnStrip8, true, "legacy layout with LR on strip 8 infers keepLR on")
        let legacy8 = try JSONEncoder().encode(Layout.standard(.sq, keepLROnStrip8: false))
        var dict8 = try JSONSerialization.jsonObject(with: legacy8) as? [String: Any] ?? [:]
        dict8.removeValue(forKey: "keepLROnStrip8")
        let decoded8 = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: dict8))
        same(decoded8.keepLROnStrip8, false, "legacy layout with custom strip 8 infers keepLR off")
    } catch { check(false, "legacy layout decode: \(error)") }
#if os(macOS)
    same(AppPresence.allCases.map(\.showsInDock), [false, true, true], "presence: dock modes")
    same(AppPresence.allCases.map(\.showsInMenuBar), [true, false, true], "presence: menu bar modes")
    let prevPresence = UserDefaults.standard.object(forKey: "appPresence")
    UserDefaults.standard.removeObject(forKey: "appPresence")
    let pb = Bridge()
    var presenceNotified = 0
    pb.onChange = { presenceNotified += 1 }
    same(pb.appPresence, .menuBar, "presence: defaults to menu bar only")
    pb.appPresence = .both; same(pb.appPresence, .both, "presence: persists both"); same(presenceNotified, 1, "presence: notifies change")
    pb.appPresence = .dock; same(pb.appPresence, .dock, "presence: persists dock"); same(presenceNotified, 2, "presence: notifies dock")
    if let prevPresence { UserDefaults.standard.set(prevPresence, forKey: "appPresence") } else { UserDefaults.standard.removeObject(forKey: "appPresence") }
#endif
}
final class MemoryStore: SettingsStore {
    var values: [String: Any] = [:]
    func string(forKey k: String) -> String? { values[k] as? String }
    func integer(forKey k: String) -> Int { values[k] as? Int ?? 0 }
    func object(forKey k: String) -> Any? { values[k] }
    func set(_ v: Any?, forKey k: String) { values[k] = v }
    func set(_ new: [String: Any?]) { for (k, v) in new { values[k] = v } }
}
do {    // Channel Pages: what's on the knobs of an open channel, as chosen in Settings
    var l = Layout.standard(.sq)
    same(l.channelPages(.input, on: .sq).map(\.name), ["main settings", "high-pass and gate", "compressor"], "pages: an input's standard ones")
    same(l.channelPages(.mix, on: .sq).map(\.name), ["main settings", "compressor", "graphic EQ, 31 to 125", "graphic EQ, 160 to 630", "graphic EQ, 800 to 3k1", "graphic EQ, 4k to 16k"], "pages: an aux's and LR's")
    same(l.channelPages(.mix, on: .cq).map(\.name), ["main settings", "compressor"], "pages: no graphic EQ on a CQ")
    for m in MixerModel.allCases { for s in PageSet.allCases {
        let items = KnobItem.list(for: s, on: m), ids = items.map(\.id)
        same(Set(ids).count, ids.count, "pages: each choice once"); check(items.allSatisfy { !$0.title.isEmpty && !$0.labels(clashes: true)[0].isEmpty && $0.labels(clashes: false)[0].count <= 5 }, "pages: each has a name and a short label")
        check(l.channelPages(s, on: m).allSatisfy { $0.knobs.count == 7 && $0.knobs.allSatisfy { $0.isEmpty || ids.contains($0) } && $0.name.clean(24) == $0.name }, "pages: the standard ones are all choices")
        // Every setting the mixer has can be reached, whole or as part of another.
        let reached = Set(items.flatMap { i -> [MixerControl] in
            switch i.job { case .dynamics(let on, let v): return [on, v]; case .band(let p): return p; default: return [i.control] }
        })
        same(reached, Set(MixerControl.list(for: s.example, on: m)), "pages: everything on the \(m.name)'s \(s.title) can be put on a knob")
    } }
    check(l.hasStandardPages(.input) && l.pages.isEmpty, "pages: nothing's saved for the standard ones")
    l.editPages(.input, on: .sq) { $0[0].knobs[6] = "compGain" }
    check(!l.hasStandardPages(.input) && l.hasStandardPages(.mix), "pages: changing an input's leaves the others"); same(l.channelPages(.input, on: .sq)[0].knobs, ["hpf", "gate", "comp", "lf", "lm", "hm", "compGain"], "pages: as chosen")
    same((try? JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(l)))?.repaired(for: .sq), l, "pages: saved and read back")
    same(l.restored(for: .sq).pages, l.pages, "pages: restoring the standard layers keeps them")
    l.editPages(.input, on: .sq) { $0[0].knobs[6] = "hf" }; check(l.pages.isEmpty, "pages: put back by hand, they're the standard ones again")
    var odd = l
    odd.pages = ["input": [.init(name: " My\npage ", knobs: ["comp", "g31", "nonsense"])] + Array(repeating: .new, count: 20), "mix": [], "other": [.new]]
    let tidy = odd.repaired(for: .sq)
    same(tidy.pages.keys.sorted(), ["input"], "pages: only the two kinds, and no pages at all means the standard ones"); same(tidy.pages["input"]?.count, 10, "pages: ten at most")
    same(tidy.pages["input"]?.first, ChannelPage(name: "Mypage", knobs: ["comp", "", "", "", "", "", ""]), "pages: without what an input hasn't got, and always 7 knobs")
    same(try? JSONDecoder().decode(Layout.self, from: Data(#"{"layers":[],"buses":[]}"#.utf8)).pages, [:], "pages: a layout from before has none")

    for (band, colour) in [("lf", 5), ("lm", 6), ("hm", 4), ("hf", 1)] {
        let its = MixerControl.allCases.filter { $0.rawValue.hasPrefix(band) }
        check(its.count >= 3 && its.allSatisfy { $0.bandColour == colour }, "colours: all of \(band.uppercased())'s settings are \(Layout.colours[colour])")
    }
    check(MixerControl.allCases.filter { $0.bandColour != nil }.count == 14, "colours: and nothing else's")
    same(MixerControl.hmWidth.text(6), "1", "a width seen in MixPad has no ~")

    // On the Extender
    let r = Rig(); r.up()
    var sent: [(MixerControl, Channel, Int)] = []
    r.c.toSet = { s, c, v in sent.append((s, c, v)); return true }
    r.c.toSelect = { _, _ in true }
    func all(_ c: Channel) -> [MixerControl: Int] {
        var d = Dictionary(uniqueKeysWithValues: MixerControl.list(for: c, on: .sq).map { ($0, $0.range.lowerBound) })
        for s in [MixerControl.hpf, .gate, .comp, .eq] where d[s] != nil { d[s] = 1 }
        d[.lfFreq] = MixerControl.raw(hz: 100); d[.hfFreq] = MixerControl.raw(hz: 12500)
        return d
    }
    r.c.settingsRead(["ip1": all(.input(1)), "ip2": all(.input(2)), "lr": all(.lr)])
    func bottoms() -> [String] { r.c.views().map { $0.bottom.trimmingCharacters(in: .whitespaces) } }
    func page(_ name: String, _ k: [String]) -> ChannelPage { .init(name: name, knobs: k + Array(repeating: "", count: 7 - k.count)) }
    r.c.handle(.knobPress(0, true)); r.run(0.6); r.c.handle(.knobPress(0, false)); r.run(4); same(r.c.opened, .input(1), "pages: Ip 1 open")
    func colours() -> [Int] { r.c.views().map(\.colour) }
    same(colours(), [7, 7, 7, 7, 5, 6, 4, 1], "colours: the EQ knobs' displays are their bands'")
    r.c.handle(.touch(4, true)); same(colours()[4], 7, "colours: a touched fader's display is its channel's again"); r.c.handle(.touch(4, false)); r.run(3); same(colours()[4], 5, "colours: and back")
    r.c.handle(.knob(0, 1)); r.run(0.5); r.c.handle(.knob(0, 1)); r.run(4); same(r.c.pageInfo?.title, "compressor", "pages: on its third page")
    r.c.layout.setPages([page("my EQ", ["lfGain", "lfFreq", "lfWidth", "hfFreq", "eq", "", "gateAttack"]), page("unused", []), page("both", ["gateAttack", "compAttack", "gateRelease", "compRelease", "comp"])], .input, on: .sq)
    same(r.c.opened, .input(1), "pages: changing them in Settings leaves the channel open"); same(r.c.pageInfo?.count, 2, "pages: a page with nothing on it is skipped"); same(r.c.pageInfo?.title, "both", "pages: on the last there is")
    same(bottoms().map { String($0.prefix(2)) }, ["Pg", "GA", "CA", "GR", "CR", "Cm", "", ""], "pages: the gate's and compressor's attack can be told apart on one page")
    same(colours(), Array(repeating: 7, count: 8), "colours: none on a page without EQ")
    r.c.handle(.knob(0, -1)); r.run(4); same(r.c.pageInfo?.title, "my EQ", "pages: knob 1 still turns them")
    same(colours(), [7, 5, 5, 5, 1, 7, 7, 7], "colours: single EQ settings have their band's too, but not the EQ's switch")
    check(bottoms()[1].hasPrefix("LF") && bottoms()[1].hasSuffix("-15"), "pages: LF gain on knob 2: \(bottoms()[1])"); check(bottoms()[2].hasPrefix("LF") && bottoms()[2].hasSuffix("Hz"), "pages: and its frequency on knob 3: \(bottoms()[2])")
    same(bottoms()[5], "EQ   on", "pages: the EQ's switch"); same(bottoms()[6], "", "pages: nothing on knob 7"); same(bottoms()[7], "A  50us", "pages: the usual label when there's only one")
    r.c.handle(.knob(1, 2)); same(sent.last?.0, .lfGain, "pages: turning knob 2 sets LF gain"); r.c.handle(.knob(2, 1)); same(sent.last?.0, .lfFreq, "pages: knob 3 its frequency")
    r.run(3); r.c.handle(.knobPress(1, true)); r.c.handle(.knobPress(1, false)); let n = sent.count; r.c.handle(.knob(1, 1)); check(sent.count == n + 1 && sent.last?.0 == .lfGain, "pages: pressing one that's a single setting does nothing")
    r.run(3); r.c.handle(.knobPress(5, true)); r.c.handle(.knobPress(5, false)); check(sent.last?.0 == .eq && sent.last?.2 == 0, "pages: pressing knob 6 switches the EQ")
    r.run(3); let m = sent.count; r.c.handle(.knob(6, 3)); r.c.handle(.knobPress(6, true)); r.c.handle(.knobPress(6, false)); same(sent.count, m, "pages: an empty knob does nothing")
    r.c.handle(.select(7, true)); r.c.handle(.select(7, false)); r.run(4); same(r.c.opened, .lr, "pages: SELECT moves to LR"); same(r.c.pageInfo?.count, 6, "pages: which has its own")
    r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false)); same(r.c.opened, nil, "pages: knob 1 goes back")
    same(colours(), Array(repeating: 7, count: 8), "colours: and the channels' own are back")
    r.c.layout.layers[0].strips[1] = ""; r.run(1); same(colours()[1], 0, "colours: an empty strip's display is off")
    r.c.layout.setPages([page("x", ["hpf", "lfGain"])], .input, on: .sq)
    r.c.handle(.knobPress(0, true)); r.run(0.6); r.c.handle(.knobPress(0, false)); r.run(4); same(colours()[1], 7, "colours: but lit while its knob does something"); same(colours()[2], 5, "colours: LF")
    r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false))
    r.c.layout.setPages((1...10).map { page("p\($0)", ["hpf"]) }, .input, on: .sq)
    r.c.handle(.knobPress(0, true)); r.run(0.6); r.c.handle(.knobPress(0, false)); r.run(4); same(bottoms()[0], "Pg 1/10", "pages: which one of ten")
    for _ in 1...9 { r.c.handle(.knob(0, 1)); r.run(0.5) }
    r.run(4); same(bottoms()[0], "Pg10/10", "pages: and the last, in the display's 7 characters")
    r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false))
    r.c.layout.setPages([page("a", []), page("b", [])], .input, on: .sq)
    r.c.handle(.knobPress(0, true)); r.run(0.6); r.c.handle(.knobPress(0, false)); r.run(4); check(r.c.opened == .input(1) && r.c.pageInfo?.title == "nothing chosen", "pages: with nothing on any page it still opens")
    r.c.handle(.knobPress(0, true)); r.c.handle(.knobPress(0, false)); same(r.c.opened, nil, "pages: and closes")
}
do {    // Require touch to move faders: this Extender's setting, not a configuration's
    let s = MemoryStore(), b = Bridge(s)
    check(b.needsTouch, "touch: needed unless it's turned off"); b.needsTouch = false
    check(!b.controller.needsTouch && s.values["needsTouch"] as? Bool == false, "touch: the setting is kept, and used at once")
    let again = Bridge(s); again.start(); check(!again.controller.needsTouch, "touch: and after starting again"); again.mixer = .cq; check(!again.controller.needsTouch, "touch: on another mixer too"); again.stop()
}
#if os(macOS)
do {    // opening the Virtual Extender Surface when the app starts: this Mac's setting, not a configuration's
    let s = MemoryStore(), b = Bridge(s)
    var told = 0
    b.onChange = { told += 1 }
    same(b.opensVirtualSurface, false, "opens surface: never chosen, in the menu bar: no")
    s.values["appPresence"] = "dock"
    same(b.opensVirtualSurface, true, "opens surface: never chosen, in the Dock alone: yes, as before")
    b.opensVirtualSurface = true
    same(s.values["opensVirtualSurface"] as? Bool, true, "opens surface: choosing what it already did keeps the choice")
    b.opensVirtualSurface = false
    same(b.opensVirtualSurface, false, "opens surface: off, in the Dock")
    b.appPresence = .menuBar; b.opensVirtualSurface = true; b.appPresence = .both
    same(b.opensVirtualSurface, true, "opens surface: on, wherever the app is shown")
    b.opensVirtualSurface = true
    same(told, 5, "opens surface: each change is told once, and nothing for choosing it again")
    same(b.configuration.sqRack, nil, "opens surface: configurations are unchanged")
}
#endif
do {    // configurations: the file, and the Mac's menu. Loading one is tested with the Raspberry Pi's parts.
    func wait(_ s: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    for (typed, want) in [("Wedding", "Wedding"), ("  A/B: c\\d\n ", "A-B- c-d"), ("../../x", "-..-x"), (".hidden", "hidden"), ("", nil), (" .. ", nil), (String(repeating: "é", count: 90), String(repeating: "é", count: 60))] as [(String, String?)] {
        same(Configuration.name(typed), want, "configurations: the name \(typed.prefix(12))")
    }
    var l = Layout.standard(.sq); l.labels = ["ip1": .init(name: " Vox\n ", colour: 1), "ip2": .init(name: "", colour: 70), "nope": .init(name: "x", colour: nil)]
    let store = MemoryStore(); store.values = ["mixer": "sq", "mixerAddress": "10.0.0.5", "faderLaw-cq": "linear", "readsNames": false]
    let b = Bridge(store), mine = b.configuration
    check(mine.mixer == .sq && mine.sq.address == "10.0.0.5" && mine.cq.address == "" && mine.midiChannel == 1 && mine.sq.faderLaw == nil && mine.cq.faderLaw == .linear && !mine.sq.readsNames && mine.cq.readsNames, "configurations: what's set is in it")
    do {
        var c = mine; c.sq.layout = l
        let back = try Configuration.read(c.data)
        same(back.sq.layout.labels, ["ip1": .init(name: "Vox", colour: 1), "ip2": .init(name: "", colour: nil)], "configurations: tidied when it's read")
        same(try Configuration.read(mine.data), mine, "configurations: the same when it's read back")
        do { _ = try Configuration.read(Data(count: Configuration.biggest + 1)); check(false, "configurations: too big") } catch { same((error as? AppError)?.code, .configurationUnreadable, "configurations: too big is MS-506") }
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()).appendingPathComponent("ms-configurations-\(UUID().uuidString)")
        let saved = Configurations(b, folder: dir)
#if os(macOS)
        let menu = ConfigurationsMenu(saved, bridge: b), m = menu.menu()
        func rows() -> [String] { menu.menuNeedsUpdate(m); return m.items.map(\.title) }
        let rest = ["", "Save Configuration…", "Export Current Configuration…", "Load from File…", "Load Parts", "Show in Finder"]
        same(rows(), ["None saved yet"] + rest, "configurations: the menu, empty")
#endif
        var done = 0
        saved.save(as: "Café") { check($0 == nil, "configurations: saved"); done += 1 }
        saved.save(as: "another") { check($0 == nil, "configurations: saved again"); done += 1 }
        wait(3) { done == 2 }
        try Data("{oops".utf8).write(to: dir.appendingPathComponent("Broken.json"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("Notes.txt"))
        saved.refresh { done += 1 }; wait(3) { done == 3 }
#if os(macOS)
        same(rows(), ["another", "Broken", "Café"] + rest, "configurations: the menu lists them"); same(m.items.prefix(3).map(\.state), [.on, .off, .off], "configurations: and ticks the last one")
        let lpItem = m.items.first { $0.title == "Load Parts" }
        check(lpItem != nil && lpItem?.toolTip == nil && lpItem?.isEnabled == true, "configurations: Load Parts submenu has no tooltip and is enabled")
        same(lpItem?.submenu?.items.map(\.title), ["another", "Café", "", "From File…"], "configurations: Load Parts lists readable configs and From File…")
        b.showLocked = true
        _ = rows()
        check(m.items.first { $0.title == "Load Parts" }?.isEnabled == false, "configurations: Load Parts disabled while Show Lock is on")
        check(m.items.first { $0.title == "Export Current Configuration…" }?.isEnabled == true, "configurations: Export Current stays enabled while Show Lock is on")
        b.showLocked = false
#endif
        check(saved.has("CAFÉ") && saved.has("cafe\u{301}") && !saved.has("Notes"), "configurations: the same name however it's typed")
        store.values["midiChannel"] = 9
#if os(macOS)
        same(rows().first, "another  (changed since)", "configurations: says it was changed"); same(m.items.first?.state, .mixed, "configurations: with a dash")
        same(m.items.first?.toolTip, "Load this one: SQ at 10.0.0.5", "configurations: says which mixer")
#endif
        var code: ErrorCode?; saved.load("Broken") { code = $0?.code; done += 1 }; wait(3) { done == 4 }
        same(code, .configurationUnreadable, "configurations: a damaged one is MS-506"); same(b.midiChannel, 9, "configurations: and nothing changed")
        check(!saved.has(Configurations.before), "configurations: nothing to keep either")
        // Partial configuration applying: each part modifies only its own fields.
        var baseSQ = Layout.standard(.sq)
        baseSQ.layers[0].name = "Base Layer"
        baseSQ.buses[0] = "aux1"
        baseSQ.labels = ["ip1": .init(name: "Base", colour: 2)]
        baseSQ.jobs = ["knob press": "open"]
        baseSQ.pages = ["input": [ChannelPage(name: "BasePg", knobs: ["hpf", "", "", "", "", "", ""])]]
        baseSQ.soloPressesSoftKeys = false
        baseSQ.keepLROnStrip8 = true
        baseSQ.followsMixer = false
        let baseCQ = Configuration.Setup(address: "10.0.0.99", faderLaw: .audio, readsNames: true, showsMeters: true, layout: .standard(.cq))
        let baseCfg = Configuration(mixer: .sq, midiChannel: 1, sqRack: nil,
                                    sq: .init(address: "10.0.0.1", faderLaw: .linear, readsNames: true, showsMeters: true, layout: baseSQ),
                                    cq: baseCQ)

        var srcSQ = Layout.standard(.sq)
        srcSQ.layers[0].name = "Src Layer"
        srcSQ.buses[0] = "aux5"
        srcSQ.labels = ["ip2": .init(name: "Src", colour: 5)]
        srcSQ.jobs = ["rec hold": "spill"]
        srcSQ.pages = ["input": [ChannelPage(name: "SrcPg", knobs: ["comp", "", "", "", "", "", ""])]]
        srcSQ.soloPressesSoftKeys = true
        srcSQ.keepLROnStrip8 = false
        srcSQ.followsMixer = true
        let srcCQ = Configuration.Setup(address: "10.0.0.200", faderLaw: .linear, readsNames: false, showsMeters: false, layout: .standard(.cq))
        let srcCfg = Configuration(mixer: .cq, midiChannel: 12, sqRack: true,
                                   sq: .init(address: "10.0.0.2", faderLaw: .audio, readsNames: false, showsMeters: false, layout: srcSQ),
                                   cq: srcCQ)
        let sameMixerSrc = Configuration(mixer: .sq, midiChannel: 12, sqRack: true, sq: srcCfg.sq, cq: srcCQ)

        let onlyConn = baseCfg.applying([.connection], from: sameMixerSrc)
        check(onlyConn.sq.address == "10.0.0.2" && onlyConn.sq.faderLaw == .audio && onlyConn.midiChannel == 12 && onlyConn.sqRack == true, "partial: connection updates connection fields")
        check(onlyConn.sq.layout == baseCfg.sq.layout && onlyConn.sq.readsNames == true && onlyConn.sq.showsMeters == true && onlyConn.cq == baseCQ, "partial: connection leaves rest untouched")

        let onlyLayers = baseCfg.applying([.layers], from: sameMixerSrc)
        check(onlyLayers.sq.layout.layers == srcSQ.layers && !onlyLayers.sq.layout.keepLROnStrip8 && onlyLayers.sq.layout.followsMixer, "partial: layers updates layers/keepLR/followsMixer")
        check(onlyLayers.sq.address == "10.0.0.1" && onlyLayers.sq.layout.buses == baseSQ.buses && onlyLayers.sq.layout.labels == baseSQ.labels && onlyLayers.sq.layout.jobs == baseSQ.jobs && onlyLayers.sq.layout.pages == baseSQ.pages && !onlyLayers.sq.layout.soloPressesSoftKeys && onlyLayers.cq == baseCQ, "partial: layers leaves rest untouched")

        let onlyBuses = baseCfg.applying([.buses], from: sameMixerSrc)
        same(onlyBuses.sq.layout.buses, srcSQ.buses, "partial: buses updates buses")
        check(onlyBuses.sq.layout.layers == baseSQ.layers && onlyBuses.sq.layout.labels == baseSQ.labels && onlyBuses.sq.layout.jobs == baseSQ.jobs && onlyBuses.sq.layout.pages == baseSQ.pages && onlyBuses.cq == baseCQ, "partial: buses leaves rest untouched")

        let onlyLabels = baseCfg.applying([.labels], from: sameMixerSrc)
        same(onlyLabels.sq.layout.labels, srcSQ.labels, "partial: labels updates labels")
        check(onlyLabels.sq.layout.layers == baseSQ.layers && onlyLabels.sq.layout.buses == baseSQ.buses && onlyLabels.sq.layout.jobs == baseSQ.jobs && onlyLabels.sq.layout.pages == baseSQ.pages && onlyLabels.cq == baseCQ, "partial: labels leaves rest untouched")

        let onlyJobs = baseCfg.applying([.jobs], from: sameMixerSrc)
        same(onlyJobs.sq.layout.jobs, srcSQ.jobs, "partial: jobs updates jobs")
        check(onlyJobs.sq.layout.layers == baseSQ.layers && onlyJobs.sq.layout.buses == baseSQ.buses && onlyJobs.sq.layout.labels == baseSQ.labels && onlyJobs.sq.layout.pages == baseSQ.pages && onlyJobs.cq == baseCQ, "partial: jobs leaves rest untouched")

        let onlyPages = baseCfg.applying([.pages], from: sameMixerSrc)
        same(onlyPages.sq.layout.pages, srcSQ.pages, "partial: pages updates pages")
        check(onlyPages.sq.layout.layers == baseSQ.layers && onlyPages.sq.layout.buses == baseSQ.buses && onlyPages.sq.layout.labels == baseSQ.labels && onlyPages.sq.layout.jobs == baseSQ.jobs && onlyPages.cq == baseCQ, "partial: pages leaves rest untouched")

        let onlyOptions = baseCfg.applying([.options], from: sameMixerSrc)
        check(!onlyOptions.sq.readsNames && !onlyOptions.sq.showsMeters && onlyOptions.sq.layout.soloPressesSoftKeys, "partial: options updates options")
        check(onlyOptions.sq.address == "10.0.0.1" && onlyOptions.sq.layout.layers == baseSQ.layers && onlyOptions.sq.layout.buses == baseSQ.buses && onlyOptions.sq.layout.labels == baseSQ.labels && onlyOptions.sq.layout.jobs == baseSQ.jobs && onlyOptions.sq.layout.pages == baseSQ.pages && onlyOptions.cq == baseCQ, "partial: options leaves rest untouched")

        let combo = baseCfg.applying([.layers, .jobs, .pages], from: sameMixerSrc)
        check(combo.sq.layout.layers == srcSQ.layers && combo.sq.layout.jobs == srcSQ.jobs && combo.sq.layout.pages == srcSQ.pages, "partial: combo updates layers, jobs, pages")
        check(combo.sq.address == "10.0.0.1" && combo.mixer == .sq && combo.sq.layout.buses == baseSQ.buses && combo.sq.layout.labels == baseSQ.labels && combo.sq.readsNames == true, "partial: combo leaves connection/buses/labels/options")

        let crossConn = baseCfg.applying([.connection], from: srcCfg)
        check(crossConn.mixer == .cq && crossConn.cq.address == "10.0.0.200" && crossConn.cq.faderLaw == .linear && crossConn.cq.layout == baseCQ.layout && crossConn.sq == baseCfg.sq, "partial: connection switches mixer without overwriting layouts")

        same(baseCfg.applying(ConfigurationPart.all, from: srcCfg), srcCfg.tidied, "partial: all parts equals full source")
        same(baseCfg.applying([], from: srcCfg), baseCfg, "partial: empty parts is a no-op")
        try? FileManager.default.removeItem(at: dir)
    } catch { check(false, "configurations: \(error)") }
}
do {    // the SQ's own protocol: framing, connecting, reading
    let stream = hex("F7 07 07 0C 00 00 01 00 7F 02 03 00 00 00 04 01 06 7F 19 00 00 00 00")
    for step in [1, 3, 23] {
        var f = NativeFramer(.sq), got: [NativeFrame] = []
        for i in stride(from: 0, to: stream.count, by: step) { f.feed(Array(stream[i..<min(i + step, stream.count)])) { got.append($0) } }
        same(got, [.init(kind: 0xF7, body: hex("07 07 0C 00 00 01 00")), .init(kind: 2, body: [4, 1, 6]), .init(kind: 0x19, body: [])], "native frames in pieces of \(step)")
    }
    var bad = NativeFramer(.sq); bad.feed(hex("7F 04 FF FF FF FF")) { _ in check(false, "absurd length") }; check(bad.broken, "an absurd length stops the reader")
    bad = NativeFramer(.sq); bad.feed(hex("48 54 54 50")) { _ in check(false, "not SQ") }; check(bad.broken, "something that isn't an SQ stops the reader")
    var h = NativeHandshake(.sq)
    same([0x02, 0x00, 0x02, 0x15, 0x0C, 0x0C].map { h.heard(.init(kind: $0, body: [4])) }, [[], [.ack], [.stateAck], [.type], [.everything], []], "handshake order")
    // Everything the app can send there, and only that. Nothing may start with F7 (a value change).
    let all: [NativeRequest] = [.meterPort(0x1234), .ack, .stateAck, .type, .everything, .stillHere] + NativeRequest.followUps
    same(all.map { $0.bytes[1] }, [0, 1, 0x14, 0x0B, 0x0A, 3, 0x0D, 0x11, 0x0F], "only read requests")
    check(all.allSatisfy { $0.bytes[0] == 0x7F && $0.bytes.count == 6 + Int($0.bytes[2]) + Int($0.bytes[3]) << 8 }, "request lengths")
    same(NativeRequest.meterPort(0x1234).bytes, hex("7F 00 02 00 00 00 34 12"), "meter port bytes")
    check(MixerSnapshot(Array(repeating: 0, count: 97375), from: .sq) == nil, "another firmware's block is refused")
    var b = [UInt8](repeating: 0, count: MixerModel.sq.map.size)
    b.replaceSubrange((884 + 0x68 * 336)..<(884 + 0x68 * 336 + 4), with: Array("Main".utf8)); b[884 + 0x68 * 336 + 332] = 3
    b[43520 + 0x68 * 300 + 97] = 0x76
    b.replaceSubrange(884..<(884 + 16), with: Array("SixteenCharName!".utf8)); b[884 + 336] = 0xFF
    b.replaceSubrange((884 + 0x68 * 336 + 16)..<(884 + 0x68 * 336 + 21), with: hex("00 FF FF 00 01"))
    b.replaceSubrange((884 + 16)..<(884 + 21), with: hex("00 00 00 00 01"))             // black: nothing to light
    b.replaceSubrange((884 + 336 + 16)..<(884 + 336 + 21), with: hex("FF 00 00 00 00"))  // not picked
    b[61] = 4; b[62] = 4; b[65] = 8; same(MixerSnapshot(b, from: .sq)?.auxes, 8, "8 auxes and 4 groups")
    b[65] = 7; same(MixerSnapshot(b, from: .sq)?.auxes, nil, "a setup that doesn't add up is left alone"); b[65] = 12; b[61] = 0; same(MixerSnapshot(b, from: .sq)?.auxes, 12, "all auxes")
    // Bytes 72-74 as a real SQ-5 sent them, with the ten inputs its MIDI never answers for.
    b.replaceSubrange(72..<75, with: hex("04 2F F0"))
    same(MixerSnapshot(b, from: .sq)?.rightHalves, [6, 18, 20, 22, 24, 28, 42, 44, 46, 48], "stereo pairs")
    same(MixerSnapshot([UInt8](repeating: 0xFF, count: MixerModel.cq.map.size), from: .cq)?.rightHalves, [], "none looked for on a CQ")
    let s = MixerSnapshot(b, from: .sq)
    same(s?.labels, ["lr": .init(name: "Main", colour: 6), "ip1": .init(name: "SixteenCharName!", colour: nil)], "names and colours, with unreadable and black ones left out")
    same(s?.db(0x68), -10, "level"); same(s?.db(0), Levels.minusInfinity, "off"); same(s?.muted(0x68), true, "mute")
    _ = MixerModel.sq.map.places.map { s?.name($0) }

    let r = Rig(); r.up()
    r.c.mixerLabels = ["ip1": .init(name: "Vox", colour: 5), "ip2": .init(name: "Gtr", colour: 2), "ip3": .init(name: "", colour: 4)]; r.c.layout.labels["ip2"] = .init(name: "Mine", colour: 7)
    same(r.c.views().prefix(3).map(\.top), ["Vox", "Mine", "Ip 3"], "a typed name beats the mixer's, which beats the default")
    same(r.c.views().prefix(4).map(\.colour), [5, 7, 4, 7], "a picked colour beats the mixer's, which beats white")
    r.c.layout.labels["ip2"] = .init(name: "Mine", colour: nil); same(r.c.views()[1].colour, 2, "automatic goes back to the mixer's colour")
    var scenes = 0; r.c.onScene = { scenes += 1 }; r.c.mixerSent([0xC0, 0x05]); same(scenes, 1, "a scene asks for names again")
    r.c.use(.cq, layout: .standard(.cq)); check(r.c.mixerLabels.isEmpty, "names don't follow to another mixer")
}
do {    // meters
    func packet(_ v: [Int: Double], kind: UInt8 = 0x16, values: Int = 584) -> [UInt8] {
        var p: [UInt8] = [0x7F, kind, UInt8(values * 2 & 0xFF), UInt8((values * 2) >> 8), 0, 0]
        for i in 0..<values { let w = Int(0x8000 + (v[i] ?? -110) * 256); p += [UInt8(w & 0xFF), UInt8(w >> 8)] }
        return p
    }
    let m = MixerMeters(packet([0: -10, 1: -9, 3: -30, 72 * 3 + 1: -20, 48 * 3: -5]), from: .sq)
    func db(_ c: Channel, _ auxes: Int? = nil) -> Double? { m?.db(c, auxes: auxes) }
    same(db(.input(1)), -9, "the louder of one side and both"); same(db(.input(2)), -30, "input 2"); same(db(.lr), -20, "LR")
    same(db(.input(48)), -110, "silence"); same(db(.dca(1)), nil, "a DCA has no meter"); same(db(.fxReturn(1)), nil, "FX returns are in the other packet")
    // 48 * 3 is the first mix: aux 1 with 12 auxes, a group with fewer.
    same(db(.aux(1), 12), -5, "aux 1 of 12"); same(db(.aux(1)), nil, "auxes wait until the setup is known")
    same(db(.aux(1), 8), -110, "aux 1 of 8 comes after 4 groups"); same(db(.aux(9), 8), nil, "no ninth aux of 8")
    same(MixerMeters(packet([56 * 3: -19, 58 * 3: -29]), from: .sq).map { [$0.db(.aux(1), auxes: 8), $0.db(.aux(2), auxes: 8)] }, [-19, -29], "8 auxes, as on a real SQ-5")
    let fx = MixerMeters(packet([471: -21, 472: -26, 489: -40], kind: 7, values: 708), from: .sq)
    same([1, 2, 4].map { fx?.db(.fxReturn($0), auxes: 8) }, [-21, -40, -110], "FX returns"); same(fx?.db(.input(1), auxes: 8), nil, "inputs aren't in that packet")
    let cq = MixerMeters(packet([0: -10, 1: 5, 15 * 3: -12, 17 * 3: -14, 18 * 3: -15, 21 * 3: -16, 32 * 3: -17, 37 * 3: -18, 38 * 3: -21, 39 * 3: -20], kind: 0x17, values: 380), from: .cq)
    same([.input(1), .input(2), .input(16), .stereo(1), .usb, .bluetooth, .aux(1), .aux(6), .lr].map { cq?.db($0, auxes: 6) }, [-10, -110, -12, -14, -15, -16, -17, -18, -20], "a CQ's meters")
    let cqfx = MixerMeters(packet([298: -21, 299: -19, 322: -30], kind: 0x09, values: 404), from: .cq)
    same([1, 2, 4].map { cqfx?.db(.fxReturn($0), auxes: 6) }, [-19, -110, -30], "CQ FX returns")
    check(cqfx?.db(.input(1), auxes: 6) == nil && cq?.db(.fxReturn(1), auxes: 6) == nil && cq?.db(.dca(1), auxes: 6) == nil && MixerMeters(packet([:]), from: .cq) == nil, "and what it has none for")
    check(MixerMeters(packet([:], kind: 0x18), from: .sq) == nil && MixerMeters(packet([:], values: 583), from: .sq) == nil && MixerMeters([], from: .sq) == nil, "other packets are ignored")
    same([-110, -42, -10, 0, 12, 14.9, 15, 18].map(MCU.meterStep), [0, 1, 6, 8, 12, 12, 14, 14], "meter steps: clip lights where the SQ's Pk does")
    same(MCU.meter(2, 9), [0xD0, 0x29], "meter bytes")

    let r = Rig(); r.up()
    func sent() -> [[UInt8]] { defer { r.surface = [] }; r.c.tick(); return r.surface.filter { $0.1[0] == 0xD0 }.map(\.1) }
    func hear(_ v: [Int: Double]) { if let m = MixerMeters(packet(v), from: .sq) { r.c.metersHeard(m) } }
    _ = sent(); same(sent(), [], "silence sends nothing")
    hear([0: -10]); hear([0: -50])
    same(sent(), [[0xD0, 0x06]], "the loudest since the last tick")
    same(sent(), [[0xD0, 0x00]], "then down"); same(sent(), [], "then quiet")
    hear([72 * 3: 16]); same(sent(), [[0xD0, 0x7E]], "LR clips on strip 8")
    r.time += 1; _ = sent(); r.time += 1; same(sent(), [[0xD0, 0x7F]], "the clip light goes out")
    r.c.show(layer: 1); hear([0: -10, 7 * 3: -10]); same(sent(), [[0xD0, 0x06]], "meters follow the layer")
    r.c.mixerAuxes = 8; r.c.show(layer: 6); hear([56 * 3: -10]); same(sent(), [[0xD0, 0x06]], "aux masters have meters")
    r.c.show(layer: 1); r.hold(1); _ = sent(); hear([58 * 3: -10]); same(sent().filter { $0[1] & 0xF > 0 }, [[0xD0, 0x76]], "sending to aux 2, strip 8 meters aux 2")
    r.hold(1); _ = sent()
    r.c.surfaceDisconnected(); hear([7 * 3: -10]); same(sent(), [], "nothing without an Extender")
}

// MARK: Live Monitor, Pause Mixer Link and Show Lock
do {
    // Ring buffers: heavy polling in Advanced never pushes real events out of Simple.
    var clockNow: TimeInterval = 100
    let log = ActivityLog()
    log.now = { clockNow }
    log.record(.tx, .mixer, .fader, "Ip 1 fader → 0 dB", bytes: [0xB0, 0x63, 0x40])
    for n in 0..<500 {
        clockNow += 0.0625
        log.record(.tx, .mixer, .poll, "Poll \(n)", bytes: [0xB0, 0x60, 0x7F], advanced: true)
    }
    same(log.events(advanced: false).map(\.text), ["Ip 1 fader → 0 dB"], "monitor: polling never evicts simple events")
    same(log.events(advanced: true).count, 1 + ActivityLog.maxDetail, "monitor: advanced merges simple + capped detail")
    check(log.events(advanced: true).first?.text == "Ip 1 fader → 0 dB", "monitor: chronological order preserved")
    same(log.rate(at: clockNow), 17, "monitor: counts messages in the last second")
    same(log.lastActivityText(at: clockNow), "active now", "monitor: active now")
    same(log.lastActivityText(at: clockNow + 12), "12 s ago", "monitor: age in seconds")
    same(ActivityLog.hex([0xF0, 0x00, 0x66], limit: 2), "F0 00 … (3 B)", "monitor: hex truncates cleanly")
    log.clear()
    same(log.events(advanced: true), [], "monitor: clear empties both buffers")

    // Reverse NRPN lookup for SQ and CQ.
    same(ParamLookup.describe(Channel.input(1).level, value: Levels.raw(db: 0, law: .linear), on: .sq, law: .linear) { _ in "Vox" }.text,
         "Ip 1 (Vox) fader → 0.0 dB", "monitor: SQ fader decoded with channel name")
    same(ParamLookup.describe(Channel.input(2).mute, value: 1, on: .sq, law: .linear) { $0.defaultName }.text,
         "Ip 2 mute ON", "monitor: SQ mute decoded")
    same(ParamLookup.describe(Channel.input(1).send(to: .aux(2)) ?? Param(0, 0), value: Levels.raw(db: -10, law: .audio), on: .cq, law: .audio) { MixerModel.cq.defaultName($0) }.text,
         "Ip 1 → Out 2 send → -10.0 dB", "monitor: CQ send decoded")

    // Controller + ActivityLog: Simple vs Advanced, scenes, no-touch warnings, Pause, Show Lock.
    let r = Rig()
    let act = ActivityLog()
    act.now = { r.time }
    r.c.activity = act
    // Offline hardware check: Extender touch & fader show in Simple view even without a mixer.
    r.c.surfaceConnected()
    r.c.surfaceSent([0x90, 104, 127] + MCU.fader(0, 8192))
    check(act.events(advanced: false).contains { $0.source == .extender && $0.text.contains("touch DOWN") }, "monitor: offline touch shows in simple view")
    check(act.events(advanced: false).contains { $0.source == .extender && $0.text.contains("fader = 8192") }, "monitor: offline fader shows in simple view")
    r.c.surfaceSent([0x90, 104, 0])

    act.clear()
    r.up()
    // Initial polls and initial reads belong in Advanced, not Simple.
    check(act.events(advanced: false).allSatisfy { $0.kind != .poll }, "monitor: initial reads and polls stay out of simple view")
    check(act.events(advanced: true).contains { $0.kind == .poll && $0.direction == .tx }, "monitor: polls appear in advanced view")

    // Mixer-side change and Extender-side change appear in Simple with raw bytes.
    act.clear()
    r.c.mixerSent(NRPN.set(Channel.input(1).level, Levels.raw(db: -6, law: .linear), channel: 1))
    check(act.events(advanced: false).contains { $0.direction == .rx && $0.source == .mixer && $0.text.contains("Ip 1 fader → -6.0 dB") && !$0.raw.isEmpty }, "monitor: mixer change appears in simple view")
    // Unchanged reply goes to Advanced only.
    let countBefore = act.events(advanced: false).count
    r.c.mixerSent(NRPN.set(Channel.input(1).level, Levels.raw(db: -6, law: .linear), channel: 1))
    same(act.events(advanced: false).count, countBefore, "monitor: unchanged reply stays out of simple view")

    // Scene recall decodes bank + PC (bank 1, PC 3 -> Scene 132).
    r.c.mixerSent([0xB0, 0x00, 0x01, 0xC0, 0x03])
    same(r.c.currentScene, 132, "monitor: bank + PC gives 1-based SQ scene")
    check(act.events(advanced: false).contains { $0.kind == .scene && $0.text == "Scene 132 recall" }, "monitor: scene recall logged")

    // Untouched fader move with Require touch ON is surfaced in Simple view (and throttled).
    act.clear()
    r.time += 1
    r.c.handle(.fader(0, 12000))
    r.c.handle(.fader(0, 12500))
    same(act.events(advanced: false).filter { $0.text.contains("without touch") }.count, 1, "monitor: no-touch fader move logged and throttled")

    // Pause Mixer Link: displays say "<model> link paused".
    r.c.mixerDisconnected()
    same(r.c.currentScene, nil, "monitor: scene clears on disconnect")
    r.c.mixerPaused = true
    same(said(r.c), "SQ link paused", "pause: Extender displays say SQ link paused")
    r.c.mixerPaused = false
    same(said(r.c), "Waiting for the SQ", "pause: unpaused goes back to Waiting")

    // Show Lock: blocks hardware REC 7+8 Steal SQ Layers while mixing keeps working.
    r.up()
    r.c.layout.followsMixer = true
    r.c.layersHeard([(1...16).map { "ip\($0)" }] + Array(repeating: Array(repeating: "", count: 32), count: 5))
    r.run(0.5)
    r.c.showLocked = true
    r.c.handle(.rec(6, true)); r.c.handle(.rec(7, true))
    check(!r.c.views().map(\.top).joined().contains("Steal"), "showLock: hardware REC 7+8 Steal is blocked")
    r.c.handle(.rec(6, false)); r.c.handle(.rec(7, false))
    r.run(0.5)
    // Normal mute still works while Show Lock is on.
    r.sets = []
    r.c.handle(.mute(0, true))
    check(!r.sets.isEmpty, "showLock: normal mixing still works")
}

// MARK: Finding mixers on the network
do {
    same(MixerFinder.name(Array("CQ18T_0001\0\0\0\0".utf8)), "CQ18T_0001", "find: the name ends at the first zero")
    same(MixerFinder.name(Array(" Stage SQ ".utf8)), "Stage SQ", "find: a name without a zero")
    check(MixerFinder.name([0, 0x41]) == nil && MixerFinder.name([UInt8]()) == nil, "find: no name, no mixer")
    same(MixerFinder.name(Array("A\nB\u{7}".utf8)), "AB", "find: nothing odd in the menu")
    same(MixerFinder.broadcast(0xC0A80134, mask: 0xFFFFFC00).map(MixerFinder.text), "192.168.3.255", "find: everyone on a /22")
    check(MixerFinder.broadcast(0xC0A80134, mask: 0xFFFFFFFF) == nil && MixerFinder.broadcast(1, mask: 0) == nil, "find: not one machine, or the whole internet")
    let sq = FoundMixer(model: .sq, name: "Stage", address: "10.0.0.5"), rack = FoundMixer(model: .sq, name: "Rack", address: "10.0.0.9"), cq = FoundMixer(model: .cq, name: "CQ18T", address: "10.0.0.6")
#if os(macOS)
    func rows(_ m: MixerModel, _ a: String, _ f: [FoundMixer], searching: Bool = false, problem: Bool = false) -> [MixerPicker.Row] {
        let r = MixerPicker.rows(m, address: a, found: f, searching: searching, problem: problem)
        same(Array(r.suffix(2)), [.line, .enter], "mixer menu: an address can always be typed")
        return Array(r.dropLast(2))
    }
#endif
    same(MixerFinder.sorted([sq, rack]), [rack, sq], "find: by name")
#if os(macOS)
    same(rows(.sq, "", [], searching: true), [.note("Searching…")], "mixer menu: searching")
    same(rows(.sq, "", []), [.note("No SQ found on this network")], "mixer menu: none")
    same(rows(.sq, "10.0.0.5", [rack, sq, cq]), [.mixer(rack, current: false), .mixer(sq, current: true), .note("CQ18T also found: choose CQ under Format")], "mixer menu: this format's mixers, and a word about the rest")
    same(rows(.cq, "10.0.0.7", [rack, sq, cq]), [.mixer(cq, current: false), .typed("10.0.0.7", missing: true), .note("2 mixers also found: choose SQ under Format")], "mixer menu: an address that didn't answer")
    same(rows(.cq, "10.0.0.5", [sq]), [.typed("10.0.0.5", missing: true), .note("No CQ found on this network"), .note("Stage also found: choose SQ under Format")], "mixer menu: an SQ's address doesn't count as a CQ")
    same(rows(.sq, "10.0.0.7", [], searching: true), [.typed("10.0.0.7", missing: false), .note("Searching…")], "mixer menu: not missing until the search ends")
    same(rows(.sq, "10.0.0.7", [], problem: true), [.typed("10.0.0.7", missing: false), .problem], "mixer menu: couldn't search")
#endif
    _ = cq
    check(MixerLink.isAddress("192.168.1.60") && !MixerLink.isAddress("mixer") && !MixerLink.isAddress("192.168.1.600") && !MixerLink.isAddress(""), "addresses")
}
print("offline: \(passed) passed, \(failures) failed")

if let i = CommandLine.arguments.firstIndex(of: "--find"), CommandLine.arguments.count > i + 1, let port = UInt16(CommandLine.arguments[i + 1]) {
    func wait(_ s: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    UserDefaults.standard.register(defaults: ["mixer": "sq", "mixerAddress": "10.255.255.1"])
    let b = Bridge(), f = MixerFinder(port: port, targets: { [0x7F000001] }, mdnsPort: port + 2, mdnsTarget: 0x7F000001)
#if os(macOS)
    let p = MixerPicker(bridge: b, finder: f), menu = p.menu()
    func titles() -> [String] { menu.items.map(\.title) }
    p.menuNeedsUpdate(menu); p.menuWillOpen(menu)
    same(titles(), ["10.255.255.1", "Searching…", "", "Enter Address…"], "find: the menu opens at once")
#else
    _ = b; f.search()
#endif
    wait(2) { f.found.count >= 2 }
    check(f.found.contains(FoundMixer(model: .cq, name: "CQ18T_0001", address: "127.0.0.1")), "find: CQ answered")
    check(f.found.contains(FoundMixer(model: .dmix, name: "dMix128 NMOS Node on test", address: "127.0.0.1")), "find: dMix answered mDNS")
    wait(2) { f.found.count == 3 }
#if os(macOS)
    same(titles().first, "Stage SQ  (127.0.0.1)", "find: an open menu fills in, even when the first question is lost")
    check(titles().contains("2 mixers also found: choose CQ or dMix under Format"), "find: lists other found mixer families")
#endif
    wait(4) { !f.searching }
    check(f.problem == nil && f.found.count == 3, "find: the search ends")
#if os(macOS)
    same(titles().dropFirst().first, "10.255.255.1  (didn't answer the search)", "find: and says who didn't answer")
    same(menu.items.map(\.state), [.off, .on, .off, .off, .off], "find: the current address is ticked")
    p.menuDidClose(menu)
#endif

    let nobody = MixerFinder(port: port + 1, targets: { [0x7F000001] }, mdnsPort: port + 3, mdnsTarget: 0x7F000001); nobody.search(); wait(4) { !nobody.searching }
    check(nobody.found.isEmpty && nobody.problem == nil, "find: nobody there isn't an error")
    let offline = MixerFinder(port: port, targets: { [] }, mdnsPort: port + 3, mdnsTarget: 0x7F000001); offline.search(); wait(4) { offline.found.isEmpty && !offline.searching }
    same(offline.problem?.code, .searchFailed, "find: no network is MS-210")
    print("find: \(failures == 0 ? "ok" : "FAILED")")
    exit(failures == 0 ? 0 : 1)
}

// MARK: The SQ's own protocol, over TCP
if let i = CommandLine.arguments.firstIndex(of: "--native"), CommandLine.arguments.count > i + 2, let port = UInt16(CommandLine.arguments[i + 1]) {
    let want = CommandLine.arguments[i + 2], began = Date(), m: MixerModel = CommandLine.arguments.contains("--cq") ? .cq : .sq
    var result: Result<MixerSnapshot, AppError>?
    let reader = NativeReader(m, host: "127.0.0.1", port: port) { result = $0 }
    reader.start()
    while result == nil, Date().timeIntervalSince(began) < 13 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    switch result {
    case .success(let s)?:
        same("ok", want, "native: read")
        if m == .cq { same(s.labels.mapValues(\.name), ["ip1": "Kick", "ip3": "Sax", "st1": "ST IN", "usb": "USB", "bt": "BT", "aux1": "Wedge", "lr": "Main"], "native: a CQ's names") }
        else { same(s.labels.mapValues(\.name), ["ip1": "Vox", "ip2": "Gtr L", "ip7": "Sax", "fxr1": "Verb", "aux1": "WedgeA", "lr": "Main"], "native: names") }
        same(s.labels["ip1"]?.colour, m == .cq ? 4 : 5, "native: colour")
        if m == .cq { same(s.labels["ip3"]?.colour, 3, "native: CQ orange maps to yellow") }
        print(String(format: "  names read in %.0f ms", Date().timeIntervalSince(began) * 1000))
    case .failure(let e)?: same(e.code.rawValue, want, "native: \(e.details)")
    case nil: check(false, "native: no result")
    }
    print("native \(want): \(failures == 0 ? "ok" : "FAILED")")
    exit(failures == 0 ? 0 : 1)
}

// MARK: The whole bridge on the SQ's real port, with the pretend mixer
if let i = CommandLine.arguments.firstIndex(of: "--bridge"), CommandLine.arguments.count > i + 1 {
    let fifo = FileHandle(forWritingAtPath: CommandLine.arguments[i + 1])
    func mixer(_ s: String) { fifo?.write(Data((s + "\n").utf8)) }
    func wait(_ s: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    let cq = CommandLine.arguments.contains("--cq")
    UserDefaults.standard.register(defaults: ["mixer": cq ? "cq" : "sq", cq ? "mixerAddress-cq" : "mixerAddress": "127.0.0.1", "midiChannel": cq ? 5 : 1])
    let all = cq ? 23 : 24          // 8 levels, 8 mutes and the pans; a CQ has none for LR
    let b = Bridge()
    b.start()
    wait(3) { b.controller.values.count >= all }
    check(b.controller.mixerOnline && b.controller.values.count == all, "bridge: connected and read the mixer")
    check(b.problems[.mixerSilent] == nil && b.problems[.mixerUnreachable] == nil, "bridge: no mixer problems")
    mixer("mute-me"); wait(10) { b.problems[.mixerSilent] != nil }
    check(b.problems[.mixerSilent] != nil, "bridge: a silent mixer is MS-203")
    mixer("talk"); wait(10) { b.problems[.mixerSilent] == nil }
    check(b.problems[.mixerSilent] == nil && !b.controller.values.isEmpty, "bridge: recovers by itself")
    wait(1) { false }
    check(b.problems[.extenderNotFound] != nil || b.problems[.midiFailed] != nil || b.surface.isConnected, "bridge: a missing Extender is reported")
    if !cq {
        check(b.readsNames, "bridge: names are read unless turned off")
        wait(4) { b.controller.mixerLabels["lr"]?.name == "Main" }
        same(b.controller.views().first?.top, "Vox", "bridge: the mixer's names are on the displays")
        check(b.problems[.namesNotRead] == nil, "bridge: no names problem")
        var meters: Set<[UInt8]> = []
        let prevSurface = b.controller.toSurface
        b.controller.toSurface = { m, k in prevSurface(m, k); if m[0] == 0xD0 { meters.insert(m) } }
        b.controller.surfaceConnected()
        wait(4) { meters.contains([0xD0, 0x06]) && meters.contains([0xD0, 0x74]) }
        check(meters.contains([0xD0, 0x06]) && meters.contains([0xD0, 0x74]), "bridge: input 1 and LR meters reach the Extender")
        wait(8) { false }                           // past every time limit on the connection
        meters = []; wait(1) { meters.contains([0xD0, 0x06]) }
        check(meters.contains([0xD0, 0x06]) && b.problems.keys.allSatisfy { $0 != .namesNotRead }, "bridge: the meters keep coming")
        b.showsMeters = false; wait(0.3) { false }; meters = []; wait(0.5) { false }
        check(!meters.contains([0xD0, 0x06]), "bridge: meters stop when turned off")
        // Solo, with the meters off. A second app listens, and solos something itself.
        var heard: [(Channel, Bool)] = [], ready = false
        let other = NativeReader(.sq, host: "127.0.0.1") { _ in }
        other.keeps = true
        other.onSnapshot = { _ in ready = true }
        other.onFrame = { if let s = MixerSnapshot.solo($0) { heard.append(s) } }
        other.start(); wait(4) { ready }; wait(1) { false }
        func press() { b.controller.handle(.solo(0, true)); b.controller.handle(.solo(0, false)) }
        press(); wait(2) { heard.count == 1 }
        check(heard.count == 1 && heard[0].0 == .input(1) && heard[0].1 && b.controller.views()[0].solo, "bridge: SOLO 1 solos input 1 on the mixer")
        press(); wait(2) { heard.count == 2 }
        check(heard.count == 2 && !heard[1].1 && !b.controller.views()[0].solo, "bridge: and switches it off again")
        other.solo(.input(2), true); wait(2) { b.controller.views()[1].solo }
        check(b.controller.views()[1].solo, "bridge: another app's solo lights the button")
        other.solo(.input(2), false); wait(2) { !b.controller.views()[1].solo }
        check(!b.controller.views()[1].solo, "bridge: and puts it out")
        b.layout.soloPressesSoftKeys = true; wait(0.5) { false }; heard = []
        press(); wait(0.5) { false }
        same(heard.count, 0, "bridge: no solo when SOLO presses SoftKeys")
        b.layout.soloPressesSoftKeys = false
        // SELECT, and somebody else selecting. The SQ shows layer B, as it said when the app connected.
        var picked: [Channel?] = []
        other.onFrame = { if let c = MixerSnapshot.selected($0) { picked.append(c) } }
        same(b.controller.sqLayers.known, 1, "bridge: the SQ said it shows layer B")
        b.controller.handle(.select(1, true)); b.controller.handle(.select(1, false)); wait(0.5) { false }
        check(b.controller.selected == nil && said(b.controller).hasSuffix("isn't on the SQ's layer B"), "bridge: SELECT 2 can't select input 2, which isn't on it, and says so: \(said(b.controller))")
        b.controller.show(layer: 2)
        b.controller.handle(.select(3, true)); b.controller.handle(.select(3, false)); wait(2) { b.controller.selected != nil }
        check(b.controller.selected == .input(18) && b.controller.views()[3].select, "bridge: SELECT 4 selects input 18, from strip 2 of layer B, and the mixer says so")
        check(!other.select(.group(1), strip: 0) && other.select(.input(21), strip: 4), "bridge: only a channel whose place is known"); wait(2) { b.controller.selected == .input(21) && picked.count == 2 }
        check(b.controller.views()[6].select && !b.controller.views()[3].select && picked == [.input(18), .input(21)], "bridge: selecting somewhere else moves the light")
        b.controller.show(layer: 0)
        b.format = .sqRack
        check(b.mixer == .sq && b.controller.sqIsRack && b.controller.mixerOnline && b.configuration.sqRack == true, "bridge: an SQ-Rack is the same SQ, still connected")
        b.controller.handle(.select(1, true)); b.controller.handle(.select(1, false)); wait(2) { b.controller.selected == .input(2) }
        check(b.controller.selected == .input(2) && b.controller.sqLayers.known == 0, "bridge: on an SQ-Rack, SELECT 2 shows layer A and selects input 2")
        b.format = .sq; check(!b.controller.sqIsRack && b.format == .sq && b.configuration.sqRack == nil, "bridge: and back to an SQ with faders")
        // Open input 1, switch its compressor and turn its high-pass and an EQ band.
        var changes: [(MixerControl, Channel, Int)] = []
        other.onFrame = { if let s = MixerSnapshot.changed($0, on: .sq) { changes.append(s) } }
        wait(5) { b.controller.settings["ip1"] != nil }
        same(b.controller.settings["ip1"]?.count, MixerControl.list(for: .input(1), on: .sq).count, "bridge: the settings are read")
        same(Set(b.controller.settings.keys.filter { !$0.hasPrefix("ip") }), Set(["lr"] + (1...8).map { "aux\($0)" }), "bridge: for LR and the 8 auxes too")
        same([b.controller.settings["aux1"]?[.compRatio], b.controller.settings["lr"]?[.geq]], [40, 1], "bridge: from the right places")
        same(b.controller.settings["ip1"]?[.compThreshold], 0x7A00, "bridge: from the right place")
        same(b.controller.rightHalves, [48], "bridge: and which inputs are stereo")
        b.controller.handle(.knobPress(0, true)); wait(2) { b.controller.opened != nil }; b.controller.handle(.knobPress(0, false))
        check(b.controller.opened == .input(1), "bridge: holding knob 1 opens input 1")
        b.controller.handle(.knobPress(3, true)); b.controller.handle(.knobPress(3, false))
        b.controller.handle(.knob(1, 12)); b.controller.handle(.knob(5, -4))
        wait(3) { changes.count == 3 }
        check(changes.map(\.0) == [.comp, .hpfFreq, .lmGain] && changes.map(\.2) == [1, 0x5396 + 4608, 0x7E00], "bridge: the mixer gets them")
        wait(3.5) { false }
        let now = b.controller.settings["ip1"]
        check(now?[.comp] == 1 && now?[.hpfFreq] == 0x5396 + 4608 && now?[.lmGain] == 0x7E00, "bridge: and agrees afterwards")
        other.set(.gate, .input(1), 1); wait(0.5) { b.controller.settings["ip1"]?[.gate] == 1 }
        same(b.controller.settings["ip1"]?[.gate], 1, "bridge: another app's change shows at once")
        check(!other.set(.lmGain, .input(1), 0xFFFF), "bridge: nothing outside a control's range is ever sent")
        for _ in 0..<2 { b.controller.handle(.knob(0, 1)); wait(0.4) { false } }
        b.controller.handle(.knob(2, 2)); wait(3.5) { false }
        check(changes.last?.0 == .compRatio && changes.last?.2 == 22 && b.controller.settings["ip1"]?[.compRatio] == 22, "bridge: the ratio on page 3 reaches the mixer, which agrees")
        b.controller.handle(.knobPress(0, true)); b.controller.handle(.knobPress(0, false))
        check(b.controller.opened == nil, "bridge: knob 1 goes back")
        // LR's graphic EQ, then an aux's, whose compressor can't be touched.
        changes = []
        b.controller.handle(.knobPress(7, true)); wait(2) { b.controller.opened != nil }; b.controller.handle(.knobPress(7, false))
        for _ in 0..<2 { b.controller.handle(.knob(0, 1)); wait(0.4) { false } }
        b.controller.handle(.knob(2, -6)); wait(3.5) { false }
        check(changes.count == 1 && changes[0].0 == .g40 && changes[0].1 == .lr && b.controller.settings["lr"]?[.g40] == 0x7A00, "bridge: LR's 40 Hz goes down 6 dB, and the mixer agrees")
        b.controller.handle(.knobPress(0, true)); b.controller.handle(.knobPress(0, false))
        b.controller.handle(.select(0, true)); wait(1) { b.controller.bus != nil }; b.controller.handle(.select(0, false)); wait(1) { false }
        b.controller.handle(.knobPress(7, true)); wait(2) { b.controller.opened != nil }; b.controller.handle(.knobPress(7, false))
        check(b.controller.opened == .aux(1), "bridge: aux 1 opens")
        b.controller.handle(.knobPress(3, true)); b.controller.handle(.knobPress(3, false)); b.controller.handle(.knob(3, 4))
        check(!other.set(.comp, .aux(1), 0) && !other.set(.compThreshold, .aux(1), 0x8000) && !other.set(.gate, .lr, 1), "bridge: an aux's compressor can't be changed from anywhere in the app")
        b.controller.handle(.knobPress(1, true)); b.controller.handle(.knobPress(1, false)); wait(1) { changes.count == 2 }
        check(changes.count == 2 && changes[1].0 == .geq && changes[1].1 == .aux(1) && changes[1].2 == 0, "bridge: but its graphic EQ can")
        b.controller.handle(.knobPress(0, true)); b.controller.handle(.knobPress(0, false))
        b.controller.handle(.select(0, true)); wait(1) { b.controller.bus == nil }; b.controller.handle(.select(0, false)); same(b.controller.bus, nil, "bridge: holding SELECT 1 again goes back")
        other.cancel()
        UserDefaults.standard.removeObject(forKey: "showsMeters")
        // Use SQ Layers: the strips come from the SQ, on B, which the pretend SQ pressed.
        b.layout.followsMixer = true; wait(3) { b.controller.followsMixer }
        same(b.controller.layerTitle(b.controller.layer), "B: faders 1-7", "bridge: the SQ's layers, on the one pressed on it")
        b.controller.handle(.rec(0, true)); b.controller.handle(.rec(0, false))
        same(Array(b.controller.views().prefix(2).map(\.top)), ["Vox", "Gtr L"], "bridge: REC 1 is its layer A")
        b.layout.followsMixer = false; check(!b.controller.followsMixer && b.controller.layer == 0, "bridge: and back to the app's own")
    }
    if cq {
        same(b.midiChannel, 1, "bridge: a CQ is always on channel 1")
        wait(4) { b.controller.mixerLabels["lr"]?.name == "Main" }
        same(b.controller.views().first?.top, "Kick", "bridge: the CQ's names are on the displays")
        check(b.controller.settings.isEmpty, "bridge: without an Extender it doesn't stay connected")
        b.controller.surfaceConnected(); wait(4) { b.controller.settings["ip1"] != nil }
        same(b.controller.settings["ip1"]?.count, 29, "bridge: with one it reads the inputs' settings")
        same(b.controller.views().first?.colour, 4, "bridge: and a colour it knows")
        same(b.controller.views()[2].colour, 3, "bridge: CQ orange maps to yellow")
        var meters: Set<[UInt8]> = []
        let prevSurface = b.controller.toSurface
        b.controller.toSurface = { m, k in prevSurface(m, k); if m[0] == 0xD0 { meters.insert(m) } }
        wait(2) { meters.contains([0xD0, 0x06]) && meters.contains([0xD0, 0x74]) }
        check(meters.contains([0xD0, 0x06]) && meters.contains([0xD0, 0x74]), "bridge: input 1 and LR meters reach the Extender")
        b.controller.show(layer: 3); meters = []
        wait(2) { meters.contains([0xD0, 0x04]) }
        check(meters.contains([0xD0, 0x04]), "bridge: CQ FX return 1 meter reaches the Extender")
        b.controller.show(layer: 0)
        // CQ solo: works even with meters turned off, confirmed by UDP 0A past the hold.
        b.showsMeters = false
        b.controller.handle(.solo(0, true)); b.controller.handle(.solo(0, false))
        wait(0.6) { false }
        check(b.controller.views()[0].solo, "bridge: CQ SOLO 1 stays lit from UDP 0A")
        b.controller.handle(.solo(0, true)); b.controller.handle(.solo(0, false))
        wait(0.6) { false }
        check(!b.controller.views()[0].solo, "bridge: and switches off again")
        b.showsMeters = true; UserDefaults.standard.removeObject(forKey: "showsMeters-cq")
        b.controller.handle(.knobPress(0, true)); wait(2) { b.controller.opened != nil }; b.controller.handle(.knobPress(0, false))
        check(b.controller.opened == .input(1), "bridge: holding knob 1 opens input 1")
        b.controller.handle(.knob(1, 12)); b.controller.handle(.knob(5, -4))
        b.controller.handle(.knobPress(3, true)); b.controller.handle(.knobPress(3, false))
        wait(2) { b.controller.settings["ip1"]?[.gate] == 1 }
        same(b.controller.settings["ip1"]?[.gate], 1, "bridge: a change made on the CQ shows at once")
        wait(8) { false }                           // past every time limit on the connection
        let now = b.controller.settings["ip1"]
        check(now?[.hpfFreq] == 0x5396 + 4608 && now?[.lmGain] == 0x7E00 && now?[.comp] == 1 && now?[.gate] == 1, "bridge: the CQ has what was turned, and is still connected")
        var refused: ErrorCode?
        let second = NativeReader(.cq, host: "127.0.0.1") { if case .failure(let e) = $0 { refused = e.code } }
        second.start(); wait(3) { refused != nil }
        same(refused, .mixerTaken, "bridge: a second app like it is told the CQ is taken")
        b.controller.handle(.knobPress(0, true)); b.controller.handle(.knobPress(0, false))
        b.readsNames = false; wait(1) { false }
        check(b.controller.settings.isEmpty && b.controller.mixerLabels.isEmpty && b.controller.mixerOnline, "bridge: turning names off lets go of the CQ")
        var free = false
        let third = NativeReader(.cq, host: "127.0.0.1") { _ in }
        third.keeps = true; third.onSnapshot = { _ in free = true }
        third.start(); wait(3) { free }; check(free, "bridge: so another app can have it")
        b.readsNames = true; wait(3) { b.problems[.mixerTaken] != nil }
        check(b.problems[.mixerTaken] != nil && b.controller.mixerOnline, "bridge: and while it does, that's MS-209 and the faders still work")
        third.cancel(); UserDefaults.standard.removeObject(forKey: "readsNames-cq")
        b.controller.surfaceDisconnected()
        // Virtual surface opens without a physical Extender, keeps the native link alive, and closes cleanly.
        var painted = 0, meterHeard = false
        b.onSurfacePaint = { _ in painted += 1 }
        b.onMeterStep = { s, step in if s == 0 && step == 6 { meterHeard = true } }
        b.virtualSurfaceOpen = true
        wait(4) { b.controller.surfaceOnline && b.controller.settings["ip1"] != nil && meterHeard }
        check(b.controller.surfaceOnline && b.problems[.extenderNotFound] == nil && painted > 0 && meterHeard, "bridge: virtual surface activates controller, meters and native settings")
        b.virtualSurfaceOpen = false
        wait(3) { !b.controller.surfaceOnline && b.controller.settings.isEmpty }
        check(!b.controller.surfaceOnline && b.controller.settings.isEmpty, "bridge: closing virtual surface releases the CQ cleanly")
        b.mixer = .sq
        check(!b.controller.mixerOnline && b.problems[.noAddress] != nil && b.controller.model == .sq, "bridge: the SQ has its own address")
        wait(0.5) { false }
        b.mixer = .cq
        wait(3) { b.controller.values.count >= all }
        check(b.controller.mixerOnline && b.controller.model == .cq && b.problems[.noAddress] == nil, "bridge: switches back to the CQ")
        UserDefaults.standard.removeObject(forKey: "mixer")
    }
    // Pause Mixer Link releases the mixer cleanly and resumes without errors, and Live Monitor captured traffic.
    check(b.activity.events(advanced: false).count > 0 && b.activity.events(advanced: true).count > b.activity.events(advanced: false).count, "bridge: Live Monitor recorded simple and advanced events")
    b.mixerPaused = true
    wait(1) { !b.controller.mixerOnline }
    check(!b.controller.mixerOnline && b.mixerPaused && b.problems[.mixerUnreachable] == nil && b.problems[.mixerSilent] == nil, "bridge: Pause Mixer Link disconnects cleanly with no errors")
    b.mixerPaused = false
    wait(3) { b.controller.mixerOnline }
    check(b.controller.mixerOnline && !b.mixerPaused, "bridge: Resume Mixer Link reconnects")
    b.stop()
    print("bridge: \(failures == 0 ? "ok" : "FAILED")")
    exit(failures == 0 ? 0 : 1)
}

// MARK: The Extender over the network, with the pretend one
final class MemorySettings: SettingsStore {
    var v: [String: Any] = [:]
    func string(forKey key: String) -> String? { v[key] as? String }
    func integer(forKey key: String) -> Int { v[key] as? Int ?? 0 }
    func object(forKey key: String) -> Any? { v[key] }
    func set(_ value: Any?, forKey key: String) { v[key] = value }
    func set(_ new: [String: Any?]) { for (k, x) in new { v[k] = x } }
}
if let i = CommandLine.arguments.firstIndex(of: "--extender"), CommandLine.arguments.count > i + 3 {
    let port = CommandLine.arguments[i + 1], fifo = FileHandle(forWritingAtPath: CommandLine.arguments[i + 2]), log = CommandLine.arguments[i + 3]
    func tell(_ s: String) { fifo?.write(Data((s + "\n").utf8)) }
    func lines(_ start: String) -> [String] { ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init).filter { $0.hasPrefix(start) } }
    func wait(_ seconds: Double, _ done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    let before = failures
    NetworkExtender.askEvery = 0.2; NetworkExtender.checkEvery = 0.2; NetworkExtender.lostAfter = 0.8
    guard let place = NetworkExtender.Place("127.0.0.1:\(port)") else { print("FAIL: place"); exit(1) }
    let n = NetworkExtender()
    var got: [UInt8] = [], changes: [Bool] = []
    n.onBytes = { got += $0 }; n.onConnectionChange = { changes.append(n.isConnected) }
    n.send([0x90, 1, 2], key: "x")                              // before it's connected: nothing to send it to
    n.start(place)
    wait(3) { n.isConnected }
    check(n.isConnected && changes == [true], "network: joins the Extender")
    let text = MCU.text(0, row: 0, "Vox")
    n.sendNow([MCU.fader(3, 12544), text, MCU.led(1, true)]); n.sendNow([MCU.meter(2, 5)])
    wait(1) { lines("MIDI").count == 4 }
    same(lines("MIDI"), [MCU.fader(3, 12544), text, MCU.led(1, true), MCU.meter(2, 5)].map { "MIDI " + $0.map { String(format: "%02x", $0) }.joined(separator: " ") }, "network: several messages in a packet arrive whole, in order")
    for k in 0..<8 { for r in 0..<2 { n.send(MCU.text(k, row: r, "Strip \(k)"), key: "t\(k)\(r)") } }
    wait(1) { lines("MIDI").count == 20 }
    same(lines("MIDI").count, 20, "network: all the displays arrive")
    tell("touch 2"); tell("fader 2 9000"); tell("lift 2"); tell("fader 2 9000")       // its numbers wrap past 65535 in here
    wait(1) { got.count == 12 }
    same(got, [0x90, 106, 127] + MCU.fader(2, 9000) + [0x90, 106, 0] + MCU.fader(2, 9000), "network: touch, fader and lift arrive")
    got = []; tell("twice"); wait(0.3); same(got, [], "network: the same packet twice counts once")
    tell("many"); wait(1) { got.count == 24 }
    same(got, [0xE2, 0, 1, 0xE2, 0, 2, 0x90, 106, 127, 0x90, 106, 0, 0xF0, 0, 0, 0x66, 0x15, 1, 0xF7, 0xB0, 17, 65], "network: running status, delays, SysEx, and the journal is left out")
    got = []; tell("touch 5"); tell("lose"); tell("lift 5"); tell("fader 1 64")
    wait(1) { got.count == 9 }
    same(got, [0x90, 109, 127, 0x80, 109, 0] + MCU.fader(1, 64), "network: a lost lift doesn't leave the fader touched")
    check(!lines("RECEIPT").isEmpty && lines("CLOCK").count > 1, "network: keeps checking, and says what arrived")
    changes = []; tell("off"); wait(3) { !n.isConnected }
    check(!n.isConnected && changes == [false] && n.why == "it stopped answering", "network: notices that it's gone (\(n.why))")
    n.send(MCU.led(1, true), key: "x"); wait(0.5); tell("on"); wait(3) { n.isConnected }
    same(changes, [false, true], "network: joins again by itself")
    got = []; tell("fader 0 128"); wait(1) { !got.isEmpty }; same(got, MCU.fader(0, 128), "network: and hears it again")
    tell("bye"); wait(1) { !n.isConnected }; check(!n.isConnected, "network: the Extender can end it")
    wait(4) { n.isConnected }; check(n.isConnected, "network: then it's asked again")
    tell("refuse"); n.reconnect(); wait(1) { n.why.hasPrefix("it refused") }
    check(!n.isConnected && n.why.hasPrefix("it refused"), "network: a refusal is told apart from silence")
    tell("accept"); wait(5) { n.isConnected }; check(n.isConnected, "network: asks again after a refusal")
    let byes = lines("GOODBYE").count; n.stop(); wait(1) { lines("GOODBYE").count > byes }
    check(!n.isConnected && lines("GOODBYE").count == byes + 1, "network: says goodbye"); wait(0.6)

    // The whole app, with no mixer: the Extender's displays still have to come and go.
    let store = MemorySettings(); store.v = ["extenderAddress": "127.0.0.1:\(port)", "extenderOnNetwork": true]
    let b = Bridge(store); b.start()
    wait(3) { b.controller.surfaceOnline }
    check(b.controller.surfaceOnline && b.extenderName == "Network (127.0.0.1:\(port))", "network: the app uses it (\(b.extenderName ?? "no"))")
    var mark = lines("MIDI").count; func texts() -> Int { lines("MIDI").dropFirst(mark).filter { $0.hasPrefix("MIDI f0 00 00 66 15 12") }.count }
    wait(0.5); tell("off"); wait(3) { !b.controller.surfaceOnline }
    check(!b.controller.surfaceOnline && b.extenderName == nil, "network: the app knows it's gone")
    wait(6) { b.problems[.extenderNoAnswer] != nil }
    check(b.problems[.extenderNoAnswer] != nil && b.problems[.extenderNotFound] == nil, "network: and says so, as MS-305")
    mark = lines("MIDI").count; tell("on"); wait(3) { texts() >= 16 }
    check(texts() >= 16 && b.problems[.extenderNoAnswer] == nil, "network: every display is drawn again when it's back (\(texts()))")
    b.extenderAddress = "here"; wait(0.2)
    check(b.problems[.extenderBadAddress] != nil && !b.controller.surfaceOnline, "network: an address that isn't one is MS-304")
    b.extenderAddress = "127.0.0.1:\(port)"; wait(3) { b.controller.surfaceOnline }
    check(b.controller.surfaceOnline && b.problems[.extenderBadAddress] == nil, "network: and the right one clears it")
    let goodbyes = lines("GOODBYE").count; b.extenderOnNetwork = false; wait(0.5)
    check(b.extenderName == b.surface.portName && lines("GOODBYE").count == goodbyes + 1 && b.extenderAddress.hasSuffix(port), "network: back to USB, and the address is kept")
    b.extenderOnNetwork = true; wait(3) { b.controller.surfaceOnline }; wait(0.3)
    mark = lines("MIDI").count; b.stop(); wait(0.5)
    check(texts() >= 16 && lines("MIDI").dropFirst(mark).allSatisfy { !$0.hasPrefix("MIDI e") }, "network: quitting clears the displays and leaves the faders (\(texts()), \(lines("MIDI").dropFirst(mark).count))")
    print("network Extender: \(failures == before ? "ok" : "FAILED")")
    exit(failures == before ? 0 : 1)
}

// MARK: Violet Audio dMix 128 offline & live tests
do {
    let before = failures
    // Fader curve matches live firmware 3.0.6
    check(abs(DMixFader.db(normalized: 0.7647058824) - 0.0) < 0.01, "dmix: 0 dB sits at 0.7647058824")
    check(abs(DMixFader.normalized(db: 0.0) - 0.7647058823531552) < 0.0001, "dmix: inverse 0 dB")
    check(abs(DMixFader.db(normalized: 1.0) - 10.0) < 0.01, "dmix: +10 dB at 1.0")
    check(DMixFader.db(normalized: 0.0) <= Levels.minusInfinity, "dmix: -inf at 0.0")
    for target in [-50.0, -30.0, -20.0, -10.0, -5.0, 0.0, 3.0, 6.0, 10.0] {
        let back = DMixFader.db(normalized: DMixFader.normalized(db: target))
        check(abs(back - target) < 0.05, "dmix: fader round-trip \(target) dB -> \(back)")
    }
    // Zero param collisions across all 237 channels and 44 buses
    var seen = Set<Param>()
    for c in MixerModel.dmix.channels {
        let mp = MixerModel.dmix.mute(c)
        check(seen.insert(mp).inserted, "dmix: unique mute param for \(c.id)")
        same(DMixMap.meaning(for: mp), .mute(c), "dmix: mute meaning \(c.id)")
        if let lp = MixerModel.dmix.level(c) {
            check(seen.insert(lp).inserted, "dmix: unique level param for \(c.id)")
            same(DMixMap.meaning(for: lp), .level(c, nil), "dmix: level meaning \(c.id)")
        }
        if let pp = MixerModel.dmix.pan(c) {
            check(seen.insert(pp).inserted, "dmix: unique pan param for \(c.id)")
            same(DMixMap.meaning(for: pp), .pan(c, nil), "dmix: pan meaning \(c.id)")
        }
        for b in MixerModel.dmix.buses {
            if let sp = MixerModel.dmix.level(c, to: b) {
                check(seen.insert(sp).inserted, "dmix: unique send param \(c.id)->\(b.id)")
                same(DMixMap.meaning(for: sp), .level(c, b), "dmix: send meaning \(c.id)->\(b.id)")
            }
            if let spp = MixerModel.dmix.pan(c, to: b) {
                check(seen.insert(spp).inserted, "dmix: unique send pan param \(c.id)->\(b.id)")
                same(DMixMap.meaning(for: spp), .pan(c, b), "dmix: send pan meaning \(c.id)->\(b.id)")
            }
        }
    }
    // Color mapping 0..11 -> X-Touch 0..7
    same(DMixMap.colour(from: 0), 7, "dmix: color 0 -> white")
    same(DMixMap.colour(from: 1), 1, "dmix: color 1 -> red")
    same(DMixMap.colour(from: 2), 3, "dmix: color 2 -> yellow")
    same(DMixMap.colour(from: 5), 2, "dmix: color 5 -> green")
    same(DMixMap.colour(from: 6), 6, "dmix: color 6 -> cyan")
    same(DMixMap.colour(from: 7), 4, "dmix: color 7 -> blue")
    same(DMixMap.colour(from: 9), 5, "dmix: color 9 -> magenta")
    // MixerControl round-trips (inverted bypass, negative gate depth, GEQ offset, shapes, Q)
    same(DMixMap.encodeControl(.eq, 1), "0", "dmix: EQ ON -> bypass=0")
    same(DMixMap.encodeControl(.eq, 0), "1", "dmix: EQ OFF -> bypass=1")
    same(DMixMap.decodeControl(.eq, "0"), 1, "dmix: bypass=0 -> EQ ON")
    same(DMixMap.decodeControl(.eq, "1"), 0, "dmix: bypass=1 -> EQ OFF")
    same(DMixMap.encodeControl(.gateDepth, MixerControl.raw(dB: 40)), "-40.00", "dmix: gate depth negated")
    same(DMixMap.decodeControl(.gateDepth, "-40"), MixerControl.raw(dB: 40), "dmix: gate depth decoded")
    same(DMixMap.controlKey(.g31, on: .lr), "m.geq.peak.2", "dmix: GEQ band 0 -> peak.2")
    same(DMixMap.controlKey(.g16k, on: .aux(1)), "a.0.geq.peak.29", "dmix: GEQ band 27 -> peak.29")
    same(DMixMap.decodeControl(.lfShape, "lshelf"), 6, "dmix: lshelf -> 6")
    same(DMixMap.encodeControl(.hfShape, 10), "lpf", "dmix: 10 -> lpf")
    same(DMixMap.widthStep(forQ: DMixMap.q(forWidthStep: 12)), 12, "dmix: Q <-> width round-trip")
    // VU meter scaling
    let vu = MixerMeters(dmixVU: ["in.pre": Data([0, 128, 240]), "m.pre": Data([180, 200])])
    check(vu?.db(.input(1), auxes: nil) == Levels.minusInfinity, "dmix: VU 0 is -inf")
    check((vu?.db(.lr, auxes: nil) ?? -200) > -10, "dmix: VU stereo picks louder side")
    // Backward-compatible Configuration (without dmix key)
    let oldJSON = """
    {"format":1,"mixer":"sq","midiChannel":1,
     "sq":{"address":"10.0.0.1","readsNames":true,"showsMeters":true,"layout":{"layers":[],"buses":[]}},
     "cq":{"address":"","readsNames":true,"showsMeters":true,"layout":{"layers":[],"buses":[]}}}
    """
    let decodedCfg = try? Configuration.read(Data(oldJSON.utf8))
    check(decodedCfg != nil && decodedCfg?.setup(.dmix).address == "", "dmix: old config JSON decodes cleanly")
    print("dmix offline: \(failures == before ? "ok" : "FAILED")")
}

// MARK: Personal Mix (dMix 128) offline safety, crypto & auth unit tests
do {
    let before = failures
    // RFC 6234 SHA-256 test vectors
    same(SHA256.hex([]), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "pmix: SHA256 empty")
    same(SHA256.hex(Array("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "pmix: SHA256 abc")
    check(SHA256.timingSafeEqual(Array("1234".utf8), Array("1234".utf8)), "pmix: timingSafeEqual match")
    check(!SHA256.timingSafeEqual(Array("1234".utf8), Array("1235".utf8)), "pmix: timingSafeEqual mismatch")
    check(!SHA256.timingSafeEqual(Array("123".utf8), Array("1234".utf8)), "pmix: timingSafeEqual length")

    // Hard level cap math
    let hotNorm = DMixFader.normalized(db: 6.0)
    let overNorm = DMixFader.normalized(db: 1.0)
    let downNorm = DMixFader.normalized(db: -6.0)
    same(PersonalMix.cappedDB(requestedNorm: hotNorm, currentDB: -10.0, maxDB: 0.0), 0.0, "pmix: cap blocks raising past 0 dB")
    same(PersonalMix.cappedDB(requestedNorm: 0.0, currentDB: -10.0, maxDB: 0.0), Levels.minusInfinity, "pmix: cap allows -inf")
    check(abs(PersonalMix.cappedDB(requestedNorm: overNorm, currentDB: 4.0, maxDB: 0.0) - 1.0) < 0.05, "pmix: cap allows turning down from +4 to +1")
    same(PersonalMix.cappedDB(requestedNorm: hotNorm, currentDB: 4.0, maxDB: 0.0), 4.0, "pmix: cap forbids raising +4 to +6")
    check(abs(PersonalMix.cappedDB(requestedNorm: downNorm, currentDB: 0.0, maxDB: 0.0) - (-6.0)) < 0.05, "pmix: cap allows normal fader below max")

    // Config persistence & corrupt file MS-508
    let tmp = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp").appendingPathComponent("ms-pmix-unit-\(getpid())")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let cfgURL = tmp.appendingPathComponent("personal-mix.json")
    let bridge = Bridge(MemorySettings())
    bridge.format = .dmix
    let pm = PersonalMix(bridge, configURL: cfgURL)
    pm.auxLinkHeard(0, 1); pm.auxLinkHeard(1, 2)   // Aux 1–2 stereo
    check(pm.isStereoAux(0) && !pm.isStereoAux(2), "pmix: stereo pair detected")
    check(pm.isValidAuxIndex(0) && !pm.isValidAuxIndex(1), "pmix: right half of stereo aux hidden")
    check(pm.allowedSourceChannel("ip1") == .input(1), "pmix: input allowed")
    check(pm.allowedSourceChannel("lr") == nil && pm.allowedSourceChannel("aux1") == nil && pm.allowedSourceChannel("dca1") == nil, "pmix: LR/aux/DCA forbidden")
    check(pm.applyAction(.init(aux: 2, action: "sendPan", channel: "ip1", pan: 0.25)) != nil, "pmix: mono aux rejects pan")
    pm.setOption("allowMaster", false)
    check(pm.applyAction(.init(aux: 0, action: "masterLevel", norm: 0.5)) != nil, "pmix: disabled master rejected")
    pm.setOption("allowMaster", true)
    pm.setOption("allowMute", false)
    check(pm.applyAction(.init(aux: 0, action: "sendMute", channel: "ip1", muted: true)) != nil, "pmix: disabled mute rejected")
    pm.setOption("allowMute", true)
    pm.setAuxPin(0, "4321")
    check(pm.verifyPin("4321", salt: pm.config.auxConfig(0).pinSalt, hash: pm.config.auxConfig(0).pinHash), "pmix: PIN verifies")
    check(!pm.verifyPin("0000", salt: pm.config.auxConfig(0).pinSalt, hash: pm.config.auxConfig(0).pinHash), "pmix: wrong PIN rejected")
    SafeFile.finish()
    let loaded = try? PersonalMixConfig.load(from: cfgURL)
    check(loaded?.auxConfig(0).hasPin == true, "pmix: PIN config persisted")
    // Corrupt JSON -> MS-508
    try? Data("{bad json".utf8).write(to: cfgURL)
    let b2 = Bridge(MemorySettings())
    _ = PersonalMix(b2, configURL: cfgURL)
    check(b2.problems[.personalMixUnreadable] != nil, "pmix: corrupt file reports MS-508")
    try? FileManager.default.removeItem(at: tmp)

    // Range response helper
    let sample = Array("0123456789ABCDEF".utf8)
    let full = WebServer.Response.rangeResponse(bytes: sample, type: "video/mp4", rangeHeader: nil)
    same(full.status, 200, "range: full 200")
    let part = WebServer.Response.rangeResponse(bytes: sample, type: "video/mp4", rangeHeader: "bytes=2-5")
    same(part.status, 206, "range: partial 206")
    same(part.body, Array("2345".utf8), "range: exact slice")
    check(part.extraHeaders.contains { $0.0 == "Content-Range" && $0.1 == "bytes 2-5/16" }, "range: Content-Range header")
    let bad = WebServer.Response.rangeResponse(bytes: sample, type: "video/mp4", rangeHeader: "bytes=99-120")
    same(bad.status, 416, "range: invalid 416")

    print("personal mix offline: \(failures == before ? "ok" : "FAILED")")
}

// MARK: iCON P1-M + D4T control surface tests
do {
    let before = failures
    // Port auto-picking (macOS Port 1 vs Port 4 iMAP, Linux ALSA suffix)
    same(SurfaceMIDI.pick(["IAC", "X-Touch-Ext", "iCON P1-M V1.03 Port 4", "iCON P1-M V1.03 Port 1"], for: .iconP1M), "iCON P1-M V1.03 Port 1", "p1m: picks Port 1 over Port 4")
    same(SurfaceMIDI.pick(["iCON P1-M 4", "iCON P1-M 2", "iCON P1-M"], for: .iconP1M), "iCON P1-M", "p1m: picks ALSA first port")
    same(SurfaceMIDI.pick(["iCON P1-M V1.03 Port 4"], for: .iconP1M), "iCON P1-M V1.03 Port 4", "p1m: falls back if only one port")
    same(SurfaceMIDI.pick(["X-Touch-Ext", "IAC"], for: .iconP1M), nil, "p1m: ignores X-Touch Extender")

    // MCU decode for P1-M master fader, master touch, Bank & Channel nav
    same(MCU.decode([0xE8, 0x00, 0x40], model: .iconP1M), .masterFader(0x2000), "p1m: decodes 0xE8 master fader")
    same(MCU.decode([0x90, 0x70, 0x7F], model: .iconP1M), .masterTouch(true), "p1m: decodes master touch on ch 1")
    same(MCU.decode([0x98, 0x70, 0x7F], model: .iconP1M), .masterTouch(true), "p1m: decodes master touch on ch 9")
    same(MCU.decode([0x90, 0x70, 0x00], model: .iconP1M), .masterTouch(false), "p1m: decodes master touch release")
    same(MCU.decode([0x90, 0x2E, 0x7F], model: .iconP1M), .bank(-1), "p1m: decodes Bank Left")
    same(MCU.decode([0x90, 0x2F, 0x7F], model: .iconP1M), .bank(1), "p1m: decodes Bank Right")
    same(MCU.decode([0x90, 0x30, 0x7F], model: .iconP1M), .channelStep(-1), "p1m: decodes Channel Left")
    same(MCU.decode([0x90, 0x31, 0x7F], model: .iconP1M), .channelStep(1), "p1m: decodes Channel Right")

    // SysEx device ID 0x14 & iCON D4T RGB color message
    let txt = MCU.text(0, row: 0, "Vox", model: .iconP1M)
    same(Array(txt.prefix(6)), [0xF0, 0x00, 0x00, 0x66, 0x14, 0x12], "p1m: MCU text uses device ID 0x14")
    let col = MCU.colours([1, 2, 4, 0, 0, 0, 0, 0], model: .iconP1M)
    same(col.count, 31, "p1m: RGB colour SysEx is 31 bytes")
    same(Array(col.prefix(6)), [0xF0, 0x00, 0x02, 0x4E, 0x16, 0x14], "p1m: RGB colour SysEx header")
    same(Array(col[6..<15]), [0x7F, 0, 0, 0, 0x7F, 0, 0, 0x30, 0x7F], "p1m: RGB triplets match")
    same(col.last, 0xF7, "p1m: RGB colour SysEx terminates with F7")

    // Controller Bank navigation + dedicated Master fader safety
    let r = Rig()
    r.c.surfaceModel = .iconP1M
    r.up()
    same(r.c.layer, 0, "p1m: starts on layer 0")
    r.c.handle(.bank(1))
    same(r.c.layer, 1, "p1m: Bank Right moves to layer 1")
    r.c.handle(.bank(-1))
    same(r.c.layer, 0, "p1m: Bank Left moves back to layer 0")
    r.c.handle(.bank(-1))
    same(r.c.layer, 0, "p1m: Bank Left clamps at 0")

    // Master fader follows LR (never sent before LR is known, or when untouched)
    r.sets = []
    r.c.handle(.masterTouch(true))
    r.c.handle(.masterFader(10000))
    same(r.sets.count, 0, "p1m: master fader sends nothing before mixer reports LR level")
    r.c.mixerSent(NRPN.set(Channel.lr.level, 8000, channel: 1))
    r.c.handle(.masterFader(10000))
    check(!r.sets.isEmpty && r.sets.last?.0 == Channel.lr.level, "p1m: master fader moves Master LR once mixer has reported it")
    r.c.handle(.masterTouch(false))
    r.sets = []
    r.c.handle(.masterFader(5000))
    same(r.sets.count, 0, "p1m: untouched master fader ignored when Require touch is ON")

    // In Sends-on-Faders mode, 9th Master fader controls active bus master
    if let b1 = r.c.layout.bus(0, on: .sq) {
        r.c.show(bus: b1)
        r.c.mixerSent(NRPN.set(b1.master.level, 8000, channel: 1))
        r.sets = []
        r.c.handle(.masterTouch(true))
        r.c.handle(.masterFader(12000))
        same(r.sets.last?.0, b1.master.level, "p1m: master fader tracks active sends bus master")
        r.c.handle(.masterTouch(false))
    }

    print("icon p1m offline: \(failures == before ? "ok" : "FAILED")")
}

if let i = CommandLine.arguments.firstIndex(of: "--dmix"), CommandLine.arguments.count > i + 3,
   let vskpPort = UInt16(CommandLine.arguments[i + 1]), let wsPort = UInt16(CommandLine.arguments[i + 2]) {
    let fifo = FileHandle(forWritingAtPath: CommandLine.arguments[i + 3])
    func dmixCmd(_ s: String) { fifo?.write(Data((s + "\n").utf8)) }
    func wait(_ s: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    let before = failures
    let store = MemorySettings()
    store.v = ["mixer": "dmix", "mixerAddress-dmix": "127.0.0.1"]
    let b = Bridge(store)
    b.dmixPort = vskpPort
    b.dmixWebPort = wsPort
    b.virtualSurfaceOpen = true
    var metersSeen = 0
    b.onMeterStep = { strip, step in if strip == 0 && step > 0 { metersSeen += 1 } }
    b.start()
    wait(3) { b.controller.mixerOnline && b.controller.mixerLabels["ip1"]?.name == "Vox" }
    check(b.controller.mixerOnline, "dmix bridge: connected over VSKP")
    same(b.controller.mixerLabels["ip1"]?.name, "Vox", "dmix bridge: read name from VSKP")
    same(b.controller.mixerLabels["ip1"]?.colour, 1, "dmix bridge: mapped color 1 -> red")
    wait(2) { b.controller.values[MixerModel.dmix.level(.input(1))!] != nil }
    let ip1Level = b.controller.values[MixerModel.dmix.level(.input(1))!] ?? 0
    check(abs(DMixFader.db(raw: ip1Level) - 0.0) < 0.05, "dmix bridge: read ip1 = 0 dB")
    // Live update from mixer
    dmixCmd("set i.0.mix -10")
    wait(2) { abs(DMixFader.db(raw: b.controller.values[MixerModel.dmix.level(.input(1))!] ?? 0) + 10.0) < 0.1 }
    check(abs(DMixFader.db(raw: b.controller.values[MixerModel.dmix.level(.input(1))!] ?? 0) + 10.0) < 0.1, "dmix bridge: live fader update")
    // Surface -> mixer
    b.controller.handle(.mute(0, true))
    wait(1) { b.controller.values[MixerModel.dmix.mute(.input(1))] == 1 }
    same(b.controller.values[MixerModel.dmix.mute(.input(1))], 1, "dmix bridge: mute sent")
    b.controller.handle(.solo(0, true))
    wait(1) { b.controller.solos.contains("ip1") }
    check(b.controller.solos.contains("ip1"), "dmix bridge: solo ON")
    // Stereo pair
    dmixCmd("set i.1.linkedLR 2")
    wait(1) { b.controller.rightHalves.contains(2) }
    check(b.controller.rightHalves.contains(2), "dmix bridge: stereo link heard")
    // Live VU meters over WebSocket
    dmixCmd("vu 1 240")
    wait(2) { metersSeen > 0 }
    check(metersSeen > 0, "dmix bridge: live VU meter steps arrived")
    // SELECT_CHANNEL sync from WebSocket
    dmixCmd("select i.0")
    wait(1) { b.controller.selected == .input(1) }
    same(b.controller.selected, .input(1), "dmix bridge: SELECT_CHANNEL received")
    // Open channel settings & change EQ
    b.controller.handle(.knobPress(0, true))
    wait(0.6)
    check(b.controller.opened == .input(1), "dmix bridge: opened ip1 settings")
    b.controller.handle(.knobPress(0, true))
    b.stop()
    print("dmix bridge: \(failures == before ? "ok" : "FAILED")")
    exit(failures == before ? 0 : 1)
}

// MARK: Over TCP, with the pretend mixer
if let i = CommandLine.arguments.firstIndex(of: "--port"), CommandLine.arguments.count > i + 3,
   let port = UInt16(CommandLine.arguments[i + 1]), let law = FaderLaw(rawValue: CommandLine.arguments[i + 2]) {
    let fifo = FileHandle(forWritingAtPath: CommandLine.arguments[i + 3])
    func mixer(_ s: String) { fifo?.write(Data((s + "\n").utf8)) }
    let before = failures, link = MixerLink(), c = Controller()
    let cq = CommandLine.arguments.contains("--cq")
    if cq { c.use(.cq, layout: .standard(.cq)) }
    var problems: [AppError] = [], ups = 0, downs = 0, motor: [Int: Int] = [:], slowest = 0.0
    c.toMixer = { link.send($0, key: $1) }
    c.toSurface = { b, _ in if b[0] & 0xF0 == 0xE0 { motor[Int(b[0] & 15)] = Int(b[2]) << 7 | Int(b[1]) } }
    link.onUp = { ups += 1; c.mixerConnected() }; link.onDown = { downs += 1; c.mixerDisconnected() }
    link.onBytes = { c.mixerSent($0) }; link.onProblem = { problems.append($0) }
    c.surfaceConnected()
    let t = Timer.common(0.05) { c.tick() }
    func wait(_ s: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    link.start(host: "127.0.0.1", port: port)
    let t0 = Date()
    wait(3) { (0..<8).allSatisfy { motor[$0] != nil } }
    check(motor.count == 8, "tcp \(law): all 8 faders placed")
    print(String(format: "  connect to all faders placed: %.0f ms", Date().timeIntervalSince(t0) * 1000))
    wait(0.5)
    same(c.law, law, "tcp \(law): taper worked out")
    let start = Date()
    mixer(law == .linear ? "set 40 02 7F 7F" : "set 40 02 7F 40")
    wait(1) { (motor[2] ?? 0) > 16000 }
    slowest = Date().timeIntervalSince(start)
    check((motor[2] ?? 0) > 16000, "tcp \(law): fader 3 follows the mixer to +10")
    print(String(format: "  mixer change to motor: %.0f ms", slowest * 1000))
    c.handle(.touch(0, true))
    for p in stride(from: 16000, through: 0, by: -100) { c.handle(.fader(0, p)); wait(0.004) }
    c.handle(.touch(0, false)); wait(1)
    same(c.values[Channel.input(1).level], 0, "tcp \(law): fader 1 ends at off")
    c.handle(.mute(1, true)); wait(1)
    same(c.values[Channel.input(2).mute], 1, "tcp \(law): mute stays after the mixer confirms it")
    mixer("drop"); wait(3) { ups == 2 }
    check(ups == 2 && downs == 1, "tcp \(law): reconnects after a drop (\(ups) up, \(downs) down)")
    wait(0.6); same(c.values[Channel.input(2).mute], 1, "tcp \(law): reads the mixer again")
    mixer("mute-me"); wait(4); check(c.silentFor > 1.5, "tcp \(law): silence noticed"); mixer("talk")
    link.stop(); same(downs, 2, "tcp \(law): stops cleanly")
    link.start(host: "127.0.0.1", port: 1); wait(4) { !problems.isEmpty }
    same(problems.first?.code, .mixerUnreachable, "tcp \(law): nobody there is MS-202")
    link.start(host: "mixer"); same(problems.last?.code, .badAddress, "tcp \(law): a bad address is MS-204")
    t.invalidate()
    print("tcp \(law): \(failures == before ? "ok" : "FAILED")")
}
exit(failures == 0 ? 0 : 1)
