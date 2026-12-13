import Foundation

// Test runner: ./test.sh. Offline checks first, then a real TCP conversation
// with Tests/fake_mixer.py when a port is given.

var passed = 0, failures = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failures += 1; print("FAIL: \(what)") } }
func same<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what): got \(a), expected \(b)") }
func hex(_ s: String) -> [UInt8] { s.split(separator: " ").compactMap { UInt8($0, radix: 16) } }
func P(_ s: String) -> Param { let b = hex(s); return Param(Int(b[0]), Int(b[1])) }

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
same(SurfaceMIDI.bytes(fromUMP: [0x20E30A0B, 0x30160000, 0x66151200, 0x30314142, 0x00000000]), hex("E3 0A 0B F0 00 00 66 15 12 00 41 F7"), "UMP to bytes")

// MARK: Extender messages
same(MCU.decode(hex("E3 00 62")), .fader(3, 0x62 << 7), "fader"); same(MCU.decode(hex("E8 00 62")), nil, "no ninth fader")
same(MCU.decode(hex("B0 11 03")), .knob(1, 3), "knob right"); same(MCU.decode(hex("B0 11 42")), .knob(1, -2), "knob left")
same(MCU.decode(hex("90 68 7F")), .touch(0, true), "touch"); same(MCU.decode(hex("90 6F 00")), .touch(7, false), "let go")
same(MCU.decode(hex("90 10 7F")), .mute(0, true), "mute"); same(MCU.decode(hex("80 18 40")), .select(0, false), "select up")
same(MCU.text(2, row: 1, "Café"), hex("F0 00 00 66 15 12 46 43 61 66 65 20 20 20 F7"), "display text")
same(MCU.text(0, row: 0, "Saxophone").count, 15, "long names are cut to 7")
same(SurfaceMIDI.pick(["IAC", "X-Touch INT", "X-Touch-Ext"]), "X-Touch-Ext", "picks the Extender")
same(SurfaceMIDI.pick(["IAC", "Morningstar MC6"]), nil, "nothing to pick")

// MARK: Controller, with a clock and a mixer made of closures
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
    func up() { c.surfaceConnected(); c.mixerConnected(); run(0.5); surface = [] }
    func change(_ p: Param, _ v: Int) { mixer[p] = v; c.mixerSent(NRPN.set(p, v, channel: 1)) }
    func motors(_ i: Int) -> [Int] { surface.filter { $0.0 == "f\(i)" }.map { Int($0.1[2]) << 7 | Int($0.1[1]) } }
    func db(_ p: Param) -> Double { Levels.db(raw: value(p), law: law) }
}

for law in [FaderLaw.linear, .audio] {
    let r = Rig(law: law)
    r.c.surfaceConnected()
    check(r.c.views().map(\.bottom).joined().hasPrefix("SQ not connected"), "says the mixer is missing")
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
    r.c.handle(.select(2, true)); same(r.c.bus, .aux(3), "SELECT 3 picks Aux 3")
    same(r.c.views().map(\.bottom).joined().trimmingCharacters(in: .whitespaces), "Sends on faders: Aux 3", "says so")
    r.run(1.5); r.sets = []
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 10000)); r.c.handle(.touch(0, false))
    same(r.sets.last?.0, Channel.input(8).send(to: .aux(3)), "fader 1 is now Ip 8's send")
    r.c.handle(.mute(7, true)); same(r.sets.last?.0, Channel.aux(3).mute, "strip 8 is the Aux 3 master")
    r.run(1)
    r.c.handle(.rec(7, true)); r.run(0.5)
    same(r.c.views()[0].fader, 0, "DCAs have no sends, so their strips rest")
    r.sets = []; r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 9000)); r.c.handle(.mute(0, true)); r.c.handle(.touch(0, false))
    same(r.sets.count, 0, "and send nothing")
    r.c.handle(.select(2, true)); same(r.c.bus, nil, "SELECT again goes back to LR")
    r.run(0.5); r.sets = []; r.c.handle(.mute(0, true)); same(r.sets.last?.0, Channel.dca(1).mute, "DCA 1 mute")
}

do {    // a CQ
    let r = Rig(law: .audio, .cq)
    r.c.surfaceConnected(); check(r.c.views().map(\.bottom).joined().hasPrefix("CQ not connected"), "names the CQ")
    r.c.mixerConnected(); r.run(0.5)
    same(r.sets.count, 0, "CQ: connecting sends nothing")
    r.c.handle(.touch(0, true)); r.c.handle(.fader(0, 0x62 << 7)); r.c.handle(.touch(0, false))
    check(r.sets.last.map { $0 == (P("40 00"), 0x62 << 7) } ?? false, "CQ: fader 1 to 0 dB")
    r.run(1); r.sets = []
    r.c.handle(.knob(0, 5)); r.c.handle(.knobPress(0, true))
    same(r.sets.last?.1, 0x2000, "CQ: pan centre is 40 00")
    r.run(1)
    // A linear-looking number must not switch the CQ to linear: 0 dB there is +6 on audio taper.
    r.change(P("40 00"), 0x76 << 7 | 0x5C); same(r.c.law, .audio, "CQ: stays on audio taper")
    r.c.handle(.rec(3, true)); r.run(0.5); r.sets = []
    same(r.c.views()[0].top, "FX 1", "CQ: FX layer")
    r.c.handle(.mute(0, true)); same(r.sets.last?.0, P("00 51"), "CQ: FX 1 mute")
    r.run(1); r.c.handle(.select(6, true)); same(r.c.bus, .fx(1), "CQ: SELECT 7 is FX 1")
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
    var f = NativeFramer(), heard: [(Channel, Bool)] = []
    f.feed(solo + hex("F7 08 15 0C 2C 00 00 00 F7 08 15 0C 2C 00 02 00 F7 07 07 0C 2C 00 01 00 F7 08 15 0C 7F 00 01 00")) { if let s = SQSnapshot.solo($0) { heard.append(s) } }
    check(heard.count == 2 && heard.allSatisfy { $0.0 == .input(45) } && heard.map(\.1) == [true, false], "solo: only real solos of known channels are heard")
}

do {    // one channel's settings on the knobs
    let r = Rig(); r.up()
    var sent: [(SQControl, Channel, Int)] = [], works = true
    r.c.toSet = { sent.append(($0, $1, $2)); return works }
    // As they were on a real SQ-5's vocal channel
    let vox: [SQControl: Int] = [.hpf: 1, .hpfFreq: 23142, .gate: 0, .gateThreshold: 23530, .comp: 1, .compThreshold: 31231, .eq: 1,
                                 .lfGain: 32208, .lfFreq: 20698, .lmGain: 31968, .lmFreq: 28727, .hmGain: 32768, .hmFreq: 42798, .hfGain: 32768, .hfFreq: 52016,
                                 .hpfSlope: 1, .gateDepth: 37888, .gateAttack: 12966, .gateHold: 30840, .gateRelease: 31584,
                                 .compRatio: 20, .compAttack: 21823, .compRelease: 31374, .compGain: 32768, .lmWidth: 16, .hmWidth: 16]
    let state = ["ip1": vox, "ip2": vox]
    func press(_ i: Int, hold: TimeInterval = 0.1) { r.c.handle(.knobPress(i, true)); r.run(hold); r.c.handle(.knobPress(i, false)) }
    func shown(_ i: Int) -> String { r.c.views()[i].bottom }
    press(0, hold: 0.7); check(r.c.opened == nil, "a channel doesn't open before the mixer has said how it's set")
    r.c.settingsRead(state); r.run(1.5); r.sets = []
    press(1); check(r.c.opened == nil && r.sets.count == 1, "a short press still centres the pan")
    r.run(2); r.sets = []
    press(0, hold: 0.7); check(r.c.opened == .input(1) && r.sets.count == 0, "holding a knob opens its channel and leaves the pan alone")
    check(r.c.views().map(\.bottom).joined().hasPrefix("Ip 1: knob 1 turns for more, presses to go back"), "and says how it works")
    r.run(1.5)
    same(r.c.views().map(\.bottom), ["<Ip 1", "HPF 130", "Gate --", "Comp -6", "LF -2.2", "LM -3.1", "HM    0", "HF    0"], "its settings are on the displays")
    let v = r.c.views()
    check(v[0].ring == 1 && v[1].ring == 5 && v[2].ring == nil && v[6].ring == 6, "what's on is lit, where it's set")
    same(v[0].top, r.c.name(.input(1)), "the strips keep their names")

    r.c.handle(.knob(1, 2)); check(sent.count == 1 && sent[0].0 == .hpfFreq && sent[0].1 == .input(1) && sent[0].2 == 23142 + 768 && r.sets.isEmpty, "knob 2 turns the high-pass, and no pan")
    same(shown(1), "HPF 146", "two semitones up")
    r.c.handle(.knob(2, -1)); same(shown(2), "Gt-36.5", "a gate that's off shows its threshold while it's turned")
    same(sent.last?.2, SQControl.raw(dB: -36.5), "in steps of half a dB")
    r.run(1.6); same(shown(2), "Gate --", "and goes back to off")
    press(2); check(sent.last?.0 == .gate && sent.last?.2 == 1, "knob 3 switches the gate on"); same(shown(2), "Gt-36.5", "and its threshold stays up")
    r.c.settingsRead(state); same(shown(2), "Gt-36.1", "an older snapshot doesn't undo what was just switched")
    r.run(2); r.c.settingsRead(state); same(shown(2), "Gate --", "after that the mixer is right")

    r.c.handle(.knob(4, 5)); check(sent.last?.0 == .lfGain, "an EQ knob turns gain"); same(shown(4), "LF +0.5", "shown with its sign")
    press(4); same(shown(4), "LF 90Hz", "a press changes it to frequency")
    r.c.handle(.knob(4, 12)); check(sent.last?.0 == .lfFreq, "and then it turns that"); same(shown(4), "LF180Hz", "an octave up")
    press(4); same(shown(4), "LF +0.5", "and back")
    press(7); same(shown(7), "HF  10k", "kHz"); press(7)
    press(5); press(5); same(shown(5), "LM  0.5", "a second press on a mid band is its width")
    r.c.handle(.knob(5, 2)); check(sent.last?.0 == .lmWidth && sent.last?.2 == 18, "a step per click"); r.c.handle(.knob(5, 99)); same(sent.last?.2, 25, "up to the last one")
    press(5); same(shown(5), "LM -3.1", "and a third is its gain again")

    // The other pages
    r.c.handle(.knob(0, 5)); same(r.c.page, 1, "turning knob 1 goes on one page, however far")
    r.c.handle(.knob(0, 1)); same(r.c.page, 1, "and not two in one flick")
    check(r.c.views().map(\.bottom).joined().hasPrefix("Page 2 of 3: high-pass and gate") && sent.last?.0 == .lmWidth, "says which, and sends nothing")
    r.run(1.6)
    same(r.c.views().map(\.bottom), ["<Ip 1", "HPF 130", "Slp  12", "Gate --", "Dep  20", "A 150us", "H 150ms", "R 200ms"], "high-pass and gate, as the mixer has them")
    check(r.c.views()[0].ring == 6 && r.c.views()[4].ring == nil, "the gate is off, so its knobs are dark")
    r.c.handle(.knob(2, 1)); check(sent.last?.0 == .hpfSlope && sent.last?.2 == 2, "slope"); same(shown(2), "Slp  18", "in dB an octave")
    r.c.handle(.knob(5, 1)); check(sent.last?.0 == .gateAttack, "gate attack"); same(shown(5), "A 165us", "a tenth longer per click")
    r.c.handle(.knob(6, 99)); same(sent.last?.2, 39912, "hold stops at the end"); same(shown(6), "Hold 5s", "at 5 seconds")
    var quiet = sent.count; press(5); press(5, hold: 0.7); same(sent.count, quiet, "pressing a knob that's only a value does nothing"); check(r.c.opened != nil, "and stays open")
    press(3); check(sent.last?.0 == .gate && sent.last?.2 == 1 && r.c.views()[4].ring != nil, "the gate's switch works here too"); press(3)
    r.c.handle(.knob(0, 1)); r.run(1.6)
    same(r.c.views().map(\.bottom), ["<Ip 1", "Comp -6", "Ratio 3", "A 4.6ms", "R 184ms", "Gain  0", "", ""], "the compressor")
    r.c.handle(.knob(2, 1)); check(sent.last?.0 == .compRatio && sent.last?.2 == 21, "ratio"); same(shown(2), "Ra ~3.2", "a step nobody has written down says so")
    quiet = sent.count; r.c.handle(.knob(7, 3)); press(7); same(sent.count, quiet, "knobs with nothing on them do nothing")
    r.c.handle(.knob(0, 1)); same(r.c.page, 2, "there's no page 4")
    r.c.handle(.knob(0, -1)); r.run(0.5); r.c.handle(.knob(0, -1)); same(r.c.page, 0, "and back to the first"); r.run(1.6); r.c.settingsRead(state); sent = []
    let before = sent.count
    press(5, hold: 0.7); check(sent.count == before + 1 && sent.last?.0 == .eq && sent.last?.2 == 0, "holding an EQ knob switches the EQ off")
    r.run(1.6); same(r.c.views()[4...7].map(\.bottom), ["LF   --", "LM   --", "HM   --", "HF   --"], "all four bands show it")
    check(r.c.views()[5].ring == nil, "and go dark")
    r.c.handle(.knob(6, 99)); same(sent.last?.2, SQControl.raw(dB: 15), "stops at the end of its range")
    let end = sent.count; r.c.handle(.knob(6, 3)); same(sent.count, end, "and sends nothing past it")

    r.c.settingHeard(.comp, .input(1), 0); same(shown(3), "Comp --", "a change from another app shows")
    works = false; press(3); same(r.c.settings["ip1"]?[.comp], 0, "what couldn't be sent doesn't change"); works = true
    r.run(2); r.c.handle(.touch(1, true)); check(!shown(1).hasPrefix("HP"), "a touched fader shows its level"); r.c.handle(.touch(1, false))
    press(0); check(r.c.opened == nil, "knob 1 goes back")
    r.run(0.1); r.sets = []; r.c.handle(.knob(0, 3)); same(r.sets.count, 1, "and the knobs are pans again")
    press(0, hold: 0.7); r.c.handle(.rec(1, true)); check(r.c.opened == nil, "changing layer goes back too")
    r.c.handle(.rec(0, true)); r.run(1)
    press(7, hold: 0.7); check(r.c.opened == nil, "LR can't be opened")
    r.run(0.5); press(0, hold: 0.7); sent = []; r.c.settingsRead([:]); r.run(2)
    press(1); r.c.handle(.knob(1, 2)); press(5, hold: 0.7); check(sent.isEmpty, "nothing is sent when the mixer's state isn't known")
    r.run(2); same(shown(1), "HPF   ?", "and the display says so")
    r.c.mixerDisconnected(); check(r.c.opened == nil, "losing the mixer closes the channel")

    for (s, value, m) in [(SQControl.eq, 1, "F7 38 11 1A 2C 00 01 00"), (.gate, 1, "F7 08 0F 0C 2C 00 01 00"), (.comp, 1, "F7 08 13 0C 2C 00 01 00"),
                          (.compThreshold, 0x7A00, "F7 38 13 0E 2C 00 00 7A"), (.hfFreq, 0xCB30, "F7 38 11 17 2C 00 30 CB"),
                          (.compRatio, 40, "F7 13 13 0F 2C 00 28 00"), (.gateHold, 24832, "F7 0F 0F 12 2C 00 00 61"), (.hpfSlope, 3, "F7 0E 0E 0E 2C 00 03 00")] {
        same(NativeRequest.set(s, place: 0x2C, value).bytes, hex(m), "\(s.name): its message")
        let f = NativeFrame(kind: 0xF7, body: Array(hex(m).dropFirst())), h = SQSnapshot.changed(f)
        check(h?.0 == s && h?.1 == .input(45) && h?.2 == value && SQSnapshot.solo(f) == nil, "\(s.name): heard from another app")
    }
    same(Set(SQControl.allCases.map { Array($0.code.dropFirst()) }).count, SQControl.allCases.count, "no two controls share a message")
    // What the mixer stores for its own default settings
    same([0x5396, 0x4797, 0x6811, 0xA72E, 0xCB30].map { SQControl.lfFreq.text($0) }, ["100", "63", "220", "2.5k", "10k"], "the SQ's frequencies")
    same([0x6200, 0x7A00, 0x8000].map { SQControl.gateThreshold.text($0) }, ["-30", "-6", "0"], "and levels")
    // The lowest and highest MixPad sends, against Allen & Heath's published ranges
    func ends(_ s: SQControl) -> [String] { [s.words(s.range.lowerBound), s.words(s.range.upperBound)] }
    same(ends(.gateAttack), ["50us", "300ms"], "gate attack's range"); same(ends(.gateHold), ["10ms", "5s"], "hold's"); same(ends(.gateRelease), ["10ms", "1s"], "release's")
    same(ends(.compAttack), ["30us", "300ms"], "compressor attack's"); same(ends(.compRelease), ["50ms", "2s"], "release's")
    same(ends(.compRatio), ["1:1", "inf:1"], "ratio's"); same(ends(.compGain), ["0 dB", "18 dB"], "make-up's"); same(ends(.gateDepth), ["0 dB", "60 dB"], "depth's")
    // As MixPad's screen showed them
    same([1, 16, 25].map { SQControl.lmWidth.text($0) }, ["1.5", "0.5", "1/9"], "EQ width in octaves")
    same([SQControl.lmFreq.words(28284), SQControl.lmGain.words(33922), SQControl.hpfFreq.words(21402), SQControl.hmFreq.words(42785)], ["282 Hz", "+4.5 dB", "100 Hz", "2.5kHz"], "frequency and gain")
    same(Set(SQControl.lmWidth.range.map { SQControl.lmWidth.text($0) }).count, 25, "a name for every width step")
    same(ends(.hpfSlope), ["12 dB/octave", "24 dB/octave"], "slope's")
    check(zip(0..<40, 1...40).allSatisfy { a, b in
        func n(_ v: Int) -> Double { Double(SQControl.compRatio.text(v).replacingOccurrences(of: "~", with: "")) ?? .infinity }
        return n(a) < n(b) }, "each ratio step is more than the last")
    check(SQSnapshot.changed(NativeFrame(kind: 0xF7, body: hex("13 13 0F 2C 00 29 00"))) == nil, "a ratio step that doesn't exist is ignored")
    for s in SQControl.allCases {
        let r = s.range
        check(r.lowerBound >= 0 && r.upperBound <= 0xFFFF && s.turned(r.lowerBound, by: -9) == r.lowerBound && s.turned(r.upperBound, by: 9) == r.upperBound, "\(s.name): stays in range")
        check(stride(from: r.lowerBound, through: r.upperBound, by: 37).allSatisfy { s.text($0).count <= 5 }, "\(s.name): fits the display")
    }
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
}
do {    // the SQ's own protocol: framing, connecting, reading
    let stream = hex("F7 07 07 0C 00 00 01 00 7F 02 03 00 00 00 04 01 06 7F 19 00 00 00 00")
    for step in [1, 3, 23] {
        var f = NativeFramer(), got: [NativeFrame] = []
        for i in stride(from: 0, to: stream.count, by: step) { f.feed(Array(stream[i..<min(i + step, stream.count)])) { got.append($0) } }
        same(got, [.init(kind: 0xF7, body: hex("07 07 0C 00 00 01 00")), .init(kind: 2, body: [4, 1, 6]), .init(kind: 0x19, body: [])], "native frames in pieces of \(step)")
    }
    var bad = NativeFramer(); bad.feed(hex("7F 04 FF FF FF FF")) { _ in check(false, "absurd length") }; check(bad.broken, "an absurd length stops the reader")
    bad = NativeFramer(); bad.feed(hex("48 54 54 50")) { _ in check(false, "not SQ") }; check(bad.broken, "something that isn't an SQ stops the reader")
    var h = NativeHandshake()
    same([0x02, 0x00, 0x02, 0x15, 0x0C, 0x0C].map { h.heard(.init(kind: $0, body: [4])) }, [nil, .ack, .stateAck, .type, .everything, nil], "handshake order")
    // Everything the app can send there, and only that. Nothing may start with F7 (a value change).
    let all: [NativeRequest] = [.meterPort(0x1234), .ack, .stateAck, .type, .everything, .stillHere] + NativeRequest.followUps
    same(all.map { $0.bytes[1] }, [0, 1, 0x14, 0x0B, 0x0A, 3, 0x0D, 0x11, 0x0F], "only read requests")
    check(all.allSatisfy { $0.bytes[0] == 0x7F && $0.bytes.count == 6 + Int($0.bytes[2]) + Int($0.bytes[3]) << 8 }, "request lengths")
    same(NativeRequest.meterPort(0x1234).bytes, hex("7F 00 02 00 00 00 34 12"), "meter port bytes")
    check(SQSnapshot(Array(repeating: 0, count: 97375)) == nil, "another firmware's block is refused")
    var b = [UInt8](repeating: 0, count: SQSnapshot.size)
    b.replaceSubrange((884 + 0x68 * 336)..<(884 + 0x68 * 336 + 4), with: Array("Main".utf8)); b[884 + 0x68 * 336 + 332] = 3
    b[43520 + 0x68 * 300 + 97] = 0x76
    b.replaceSubrange(884..<(884 + 16), with: Array("SixteenCharName!".utf8)); b[884 + 336] = 0xFF
    b.replaceSubrange((884 + 0x68 * 336 + 16)..<(884 + 0x68 * 336 + 21), with: hex("00 FF FF 00 01"))
    b.replaceSubrange((884 + 16)..<(884 + 21), with: hex("00 00 00 00 01"))             // black: nothing to light
    b.replaceSubrange((884 + 336 + 16)..<(884 + 336 + 21), with: hex("FF 00 00 00 00"))  // not picked
    b[61] = 4; b[62] = 4; b[65] = 8; same(SQSnapshot(b)?.auxes, 8, "8 auxes and 4 groups")
    b[65] = 7; same(SQSnapshot(b)?.auxes, nil, "a setup that doesn't add up is left alone"); b[65] = 12; b[61] = 0; same(SQSnapshot(b)?.auxes, 12, "all auxes")
    let s = SQSnapshot(b)
    same(s?.labels, ["lr": .init(name: "Main", colour: 6), "ip1": .init(name: "SixteenCharName!", colour: nil)], "names and colours, with unreadable and black ones left out")
    same(s?.db(0x68), -10, "level"); same(s?.db(0), Levels.minusInfinity, "off"); same(s?.muted(0x68), true, "mute")
    _ = SQSnapshot.places.map { s?.name($0) }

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
    let m = SQMeters(packet([0: -10, 1: -9, 3: -30, 72 * 3 + 1: -20, 48 * 3: -5]))
    func db(_ c: Channel, _ auxes: Int? = nil) -> Double? { m?.db(c, auxes: auxes) }
    same(db(.input(1)), -9, "the louder of one side and both"); same(db(.input(2)), -30, "input 2"); same(db(.lr), -20, "LR")
    same(db(.input(48)), -110, "silence"); same(db(.dca(1)), nil, "a DCA has no meter"); same(db(.fxReturn(1)), nil, "FX returns are in the other packet")
    // 48 * 3 is the first mix: aux 1 with 12 auxes, a group with fewer.
    same(db(.aux(1), 12), -5, "aux 1 of 12"); same(db(.aux(1)), nil, "auxes wait until the setup is known")
    same(db(.aux(1), 8), -110, "aux 1 of 8 comes after 4 groups"); same(db(.aux(9), 8), nil, "no ninth aux of 8")
    same(SQMeters(packet([56 * 3: -19, 58 * 3: -29])).map { [$0.db(.aux(1), auxes: 8), $0.db(.aux(2), auxes: 8)] }, [-19, -29], "8 auxes, as on a real SQ-5")
    let fx = SQMeters(packet([471: -21, 472: -26, 489: -40], kind: 7, values: 708))
    same([1, 2, 4].map { fx?.db(.fxReturn($0), auxes: 8) }, [-21, -40, -110], "FX returns"); same(fx?.db(.input(1), auxes: 8), nil, "inputs aren't in that packet")
    check(SQMeters(packet([:], kind: 0x18)) == nil && SQMeters(packet([:], values: 583)) == nil && SQMeters([]) == nil, "other packets are ignored")
    same([-110, -42, -10, 0, 12, 14.9, 15, 18].map(MCU.meterStep), [0, 1, 6, 8, 12, 12, 14, 14], "meter steps: clip lights where the SQ's Pk does")
    same(MCU.meter(2, 9), [0xD0, 0x29], "meter bytes")

    let r = Rig(); r.up()
    func sent() -> [[UInt8]] { defer { r.surface = [] }; r.c.tick(); return r.surface.filter { $0.1[0] == 0xD0 }.map(\.1) }
    func hear(_ v: [Int: Double]) { if let m = SQMeters(packet(v)) { r.c.metersHeard(m) } }
    _ = sent(); same(sent(), [], "silence sends nothing")
    hear([0: -10]); hear([0: -50])
    same(sent(), [[0xD0, 0x06]], "the loudest since the last tick")
    same(sent(), [[0xD0, 0x00]], "then down"); same(sent(), [], "then quiet")
    hear([72 * 3: 16]); same(sent(), [[0xD0, 0x7E]], "LR clips on strip 8")
    r.time += 1; _ = sent(); r.time += 1; same(sent(), [[0xD0, 0x7F]], "the clip light goes out")
    r.c.show(layer: 1); hear([0: -10, 7 * 3: -10]); same(sent(), [[0xD0, 0x06]], "meters follow the layer")
    r.c.mixerAuxes = 8; r.c.show(layer: 6); hear([56 * 3: -10]); same(sent(), [[0xD0, 0x06]], "aux masters have meters")
    r.c.show(layer: 1); r.c.handle(.select(1, true)); hear([58 * 3: -10]); same(sent().filter { $0[1] & 0xF > 0 }, [[0xD0, 0x76]], "sending to aux 2, strip 8 meters aux 2")
    r.c.handle(.select(1, true)); _ = sent()
    r.c.surfaceDisconnected(); hear([7 * 3: -10]); same(sent(), [], "nothing without an Extender")
}
print("offline: \(passed) passed, \(failures) failed")

// MARK: The SQ's own protocol, over TCP
if let i = CommandLine.arguments.firstIndex(of: "--native"), CommandLine.arguments.count > i + 2, let port = UInt16(CommandLine.arguments[i + 1]) {
    let want = CommandLine.arguments[i + 2], began = Date()
    var result: Result<SQSnapshot, AppError>?
    let reader = NativeReader(host: "127.0.0.1", port: port) { result = $0 }
    reader.start()
    while result == nil, Date().timeIntervalSince(began) < 13 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    switch result {
    case .success(let s)?:
        same("ok", want, "native: read")
        same(s.labels.mapValues(\.name), ["ip1": "Vox", "ip2": "Gtr L", "ip7": "Sax", "fxr1": "Verb", "aux1": "WedgeA", "lr": "Main"], "native: names")
        same(s.labels["ip1"]?.colour, 5, "native: colour")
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
        b.controller.toSurface = { m, _ in if m[0] == 0xD0 { meters.insert(m) } }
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
        let other = NativeReader(host: "127.0.0.1") { _ in }
        other.keeps = true
        other.onSnapshot = { _ in ready = true }
        other.onFrame = { if let s = SQSnapshot.solo($0) { heard.append(s) } }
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
        // Open input 1, switch its compressor and turn its high-pass and an EQ band.
        var changes: [(SQControl, Channel, Int)] = []
        other.onFrame = { if let s = SQSnapshot.changed($0) { changes.append(s) } }
        wait(5) { b.controller.settings["ip1"] != nil }
        same(b.controller.settings["ip1"]?.count, SQControl.allCases.count, "bridge: the settings are read")
        same(b.controller.settings["ip1"]?[.compThreshold], 0x7A00, "bridge: from the right place")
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
        other.cancel()
        UserDefaults.standard.removeObject(forKey: "showsMeters")
    }
    if cq {
        same(b.midiChannel, 1, "bridge: a CQ is always on channel 1")
        b.mixer = .sq
        check(!b.controller.mixerOnline && b.problems[.noAddress] != nil && b.controller.model == .sq, "bridge: the SQ has its own address")
        wait(0.5) { false }
        b.mixer = .cq
        wait(3) { b.controller.values.count >= all }
        check(b.controller.mixerOnline && b.controller.model == .cq && b.problems[.noAddress] == nil, "bridge: switches back to the CQ")
        UserDefaults.standard.removeObject(forKey: "mixer")
    }
    b.stop()
    print("bridge: \(failures == 0 ? "ok" : "FAILED")")
    exit(failures == 0 ? 0 : 1)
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
