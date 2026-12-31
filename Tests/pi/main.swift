import Foundation

// The Raspberry Pi's own parts, run on a Mac by `./test.sh --pi`. A pair of
// connected sockets stands in for the Extender's MIDI file.

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL: \(what)") } }
func same<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what): \(a), expected \(b)") }
func wait(_ s: TimeInterval, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(s)
    while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
}
Platform.useOwnWords()
var logged = ""
ErrorReporter.write = { logged += $0 }

// MARK: Finding the port
let cards = """
 0 [vc4hdmi0       ]: vc4-hdmi - vc4-hdmi-0
                      vc4-hdmi-0
 1 [XTouch         ]: USB-Audio - X-Touch
                      Behringer X-Touch at usb-0000:01:00.0-1.1, full speed
 2 [XTouchExt      ]: USB-Audio - X-Touch-Ext
                      Behringer X-Touch-Ext at usb-0000:01:00.0-1.2, full speed

"""
let listed = SurfaceMIDI.list(cards: cards, devices: ["controlC0", "midiC2D0", "midiC1D1", "midiC1D0", "seq", "midiCxD0", "pcmC0D0p", "midiC10D0"])
same(listed, [.init(name: "X-Touch", path: "/dev/snd/midiC1D0"), .init(name: "X-Touch 2", path: "/dev/snd/midiC1D1"),
              .init(name: "X-Touch-Ext", path: "/dev/snd/midiC2D0"), .init(name: "MIDI 10", path: "/dev/snd/midiC10D0")], "ports: named after their cards")
same(SurfaceMIDI.pick(listed.map(\.name)), "X-Touch-Ext", "ports: the Extender is picked over the X-Touch")
same(SurfaceMIDI.list(cards: "--- no soundcards ---\n", devices: []), [], "ports: none")

// MARK: The port itself
final class PretendExtender {
    private(set) var mine: Int32 = -1
    var heard: [UInt8] = []
    /// Gives the app its end.
    func plugIn() -> Int32 {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return -1 }
        mine = pair[0]
        Net.dontBlock(pair[0]); Net.dontBlock(pair[1])
        var small: Int32 = 2048                 // about what a USB MIDI port holds
        setsockopt(pair[1], SOL_SOCKET, SO_SNDBUF, &small, 4); setsockopt(pair[0], SOL_SOCKET, SO_RCVBUF, &small, 4)
        return pair[1]
    }
    func pullOut() { if mine >= 0 { close(mine) }; mine = -1 }
    func say(_ b: [UInt8]) { _ = write(mine, b, b.count) }
    func listen() {
        var b = [UInt8](repeating: 0, count: 65536)
        while mine >= 0 { let n = read(mine, &b, b.count); if n > 0 { heard += b[..<n] } else { return } }
    }
}
let extender = PretendExtender()
var plugged = false, refuse = false, opened = 0
SurfaceMIDI.lookEvery = 0.05
SurfaceMIDI.ports = { plugged ? [.init(name: "X-Touch-Ext", path: "/dev/snd/midiC1D0")] : [] }
SurfaceMIDI.openPort = { _ in if refuse { errno = EACCES; return -1 }; opened += 1; return extender.plugIn() }
signal(SIGPIPE, SIG_IGN)

do {
    let s = SurfaceMIDI()
    var changes = 0, got: [UInt8] = [], problems: [AppError] = []
    s.onConnectionChange = { changes += 1 }; s.onBytes = { got += $0 }; s.onSendError = { problems.append($0) }
    do { try s.start() } catch { check(false, "midi: starts with nothing plugged in") }
    wait(0.2); check(!s.isConnected && changes == 0, "midi: nothing there")
    s.send([0x90, 0, 0], key: "x")              // goes nowhere
    plugged = true; wait(1) { s.isConnected }
    check(s.isConnected && s.portName == "X-Touch-Ext" && changes == 1, "midi: found when it's plugged in")
    extender.say([0xE0, 0x10, 0x20]); wait(1) { got.count == 3 }
    same(got, [0xE0, 0x10, 0x20], "midi: what it sends arrives")
    for v in 0..<100 { s.send([0xE0, UInt8(v), 0x40], key: "fader0") }
    wait(0.3); extender.listen()
    same(Array(extender.heard.suffix(3)), [0xE0, 99, 0x40], "midi: the newest level gets there")
    check(extender.heard.count <= 6, "midi: the ones in between don't")
    // More than it can hold: nothing is lost or cut in half, and nothing waits for it.
    extender.heard = []
    let began = Date()
    for n in 0..<400 { s.sendNow([0xF0] + Array(repeating: UInt8(n % 100), count: 48) + [0xF7]) }
    check(Date().timeIntervalSince(began) < 0.5, "midi: a full port doesn't hold up the faders")
    check(s.isSending, "midi: the rest is waiting")
    wait(5) { extender.listen(); return extender.heard.count >= 400 * 50 }
    same(extender.heard.count, 400 * 50, "midi: all of it arrives in the end")
    check((0..<400).allSatisfy { extender.heard.count >= ($0 + 1) * 50 && extender.heard[$0 * 50] == 0xF0 && extender.heard[$0 * 50 + 1] == UInt8($0 % 100) && extender.heard[$0 * 50 + 49] == 0xF7 }, "midi: in order, in one piece")
    wait(0.1); check(!s.isSending, "midi: and then nothing is waiting")
    plugged = false; extender.pullOut(); wait(1) { !s.isConnected }
    check(!s.isConnected && changes == 2 && s.portName == nil, "midi: pulled out")
    plugged = true; wait(1) { s.isConnected }
    check(s.isConnected && changes == 3, "midi: and back")
    let before = opened; extender.pullOut(); wait(1) { opened > before && s.isConnected }
    check(s.isConnected, "midi: back even when it was too quick to see it gone")
    s.exactName = "Something else"; check(!s.isConnected, "midi: another port was asked for")
    s.exactName = nil; check(s.isConnected, "midi: found by itself again")
    s.reconnect(); check(s.isConnected, "midi: reconnect")
    refuse = true; s.reconnect(); wait(0.5)
    check(!s.isConnected && problems.map(\.code) == [.midiFailed], "midi: not being allowed is MS-301, once")
    refuse = false; wait(1) { s.isConnected }; check(s.isConnected, "midi: works once it's allowed")
    plugged = false; extender.pullOut(); wait(0.3)
    s.onConnectionChange = {}
}

// MARK: Settings
let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp").appendingPathComponent("ms-pi-\(getpid())")
setenv("MS_FOLDER", folder.path, 1)
do {
    let file = folder.appendingPathComponent("config.json")
    let a = FileSettings()
    same(a.text, "", "settings: none yet")
    same(a.change(["mixer=cq", "mixerAddress=10.0.0.5", "faderLaw=audio", "readsNames=off", "midiChannel=3"]), nil, "settings: a good line")
    SafeFile.finish()
    let b = FileSettings(), bridge = Bridge(b)
    check(bridge.mixer == .cq && bridge.mixerAddress == "10.0.0.5" && bridge.faderLaw == .audio && !bridge.readsNames && bridge.showsMeters, "settings: the bridge reads them back")
    check(b.object(forKey: "mixerAddress") == nil && b.string(forKey: "mixerAddress-cq") == "10.0.0.5", "settings: under the same names as on the Mac")
    same(b.change(["sqRack=on"]), nil, "settings: an SQ-Rack"); SafeFile.finish(); check(Bridge(FileSettings()).sqRack, "settings: read back")
    same(b.change(["sqRack=off"]), nil, "settings: not one"); SafeFile.finish()
    same(b.change(["needsTouch=off"]), nil, "settings: faders without touch"); SafeFile.finish(); check(!Bridge(FileSettings()).needsTouch, "settings: read back")
    same(b.change(["needsTouch=on"]), nil, "settings: with touch"); SafeFile.finish(); check(Bridge(FileSettings()).needsTouch, "settings: read back too")
    same(b.change(["showLocked=on"]), nil, "settings: Show Lock on"); SafeFile.finish(); check(Bridge(FileSettings()).showLocked, "settings: Show Lock read back")
    same(b.change(["showLocked=off"]), nil, "settings: Show Lock off"); SafeFile.finish(); check(!Bridge(FileSettings()).showLocked, "settings: Show Lock off read back")
    same(b.change(["showLocked=off"]), nil, "settings: Show Lock off"); SafeFile.finish(); check(!Bridge(FileSettings()).showLocked, "settings: Show Lock off read back")
    same(b.change(["mixer=dmix", "mixerAddress=10.0.0.9"]), nil, "settings: dMix 128"); SafeFile.finish()
    let dm = Bridge(FileSettings()); check(dm.mixer == .dmix && dm.mixerAddress == "10.0.0.9", "settings: dMix read back")
    same(b.change(["mixer=cq", "mixerAddress=10.0.0.5"]), nil, "settings: back to CQ"); SafeFile.finish()
    for bad in ["needsTouch=no", "showLocked=yes", "mixer=x32", "mixerAddress=10.0.0", "midiChannel=17", "faderLaw=log", "showsMeters=maybe", "volume=11", "mixer", "sqRack=yes", "mixer=sqrack"] {
        check(b.change(["midiChannel=9", bad]) != nil, "settings: \(bad) is refused")
    }
    SafeFile.finish()
    same(FileSettings().integer(forKey: "midiChannel"), 3, "settings: a refused line changes nothing")
    same(b.change(["midiChannel=4", "midiChannel=5"]), nil, "settings: twice in one line"); same(b.integer(forKey: "midiChannel"), 5, "settings: the last one counts")
    same(b.change(["faderLaw=automatic"]), nil, "settings: automatic"); check(bridge.faderLaw == nil, "settings: clears the fader law")
    SafeFile.finish(); try Data("{\"mixer\": ".utf8).write(to: file); logged = ""
    let c = FileSettings()
    check(c.text == "" && logged.contains("MS-503"), "settings: a damaged file is MS-503")
    check(FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.unreadable.json").path), "settings: and is kept")
    var problem: ErrorCode?
    let d = FileSettings(URL(fileURLWithPath: "/dev/null/config.json")); d.onProblem = { problem = $0.code }
    d.set("sq", forKey: "mixer"); wait(2) { problem != nil }; same(problem, .settingsNotSaved, "settings: nowhere to save is MS-504")
} catch { check(false, "settings: \(error)") }

// MARK: The whole thing with an Extender and no mixer
do {
    let store = FileSettings(); _ = store.change(["mixer=sq"])
    let b = Bridge(store)
    b.start()
    check(b.problems[.noAddress] != nil && b.problems[.noAddress]?.code.hint.contains("settings page") == true, "bridge: says where to set the address")
    plugged = true; extender.heard = []; wait(1) { b.controller.surfaceOnline }
    wait(1); extender.listen()
    check(b.controller.surfaceOnline && extender.heard.contains(0xF0), "bridge: draws on the Extender")
    extender.heard = []; b.stop(); wait(0.5) { !b.surface.isSending }; extender.listen()
    check(extender.heard.contains(0xF0), "bridge: the displays go dark when it stops")
    var parser = MIDIParser(), moved = false
    parser.feed(extender.heard) { if $0[0] & 0xF0 == 0xE0 { moved = true } }
    check(!moved, "bridge: and the faders don't move")
}
// MARK: The settings page: what it may change, and what it refuses
do {
    let store = FileSettings()
    store.set(["mixer": "sq", "mixerAddress": "", "midiChannel": nil])
    let b = Bridge(store); b.start()
    let page = SettingsPage(b)
    func make(_ c: SettingsPage.Change) -> ErrorCode? {
        var answer: AppError?, answered = false
        page.change(c) { answer = $0; answered = true }
        wait(3) { answered }; check(answered, "page: \(c.what) is answered")
        return answer?.code
    }
    func sq(_ what: String, _ set: (inout SettingsPage.Change) -> Void = { _ in }) -> ErrorCode? {
        var c = SettingsPage.Change(what: what, mixer: "sq"); set(&c); return make(c)
    }
    same(sq("strip") { $0.layer = 0; $0.strip = 2; $0.channel = "ip9"; $0.name = "Kick\n drum"; $0.colour = 1; $0.bus = "aux3" }, nil, "page: a strip")
    same(b.layout.layers[0].strips[2], "ip9", "page: its channel"); same(b.layout.buses[2], "aux3", "page: its bus")
    same(b.layout.labels["ip9"], .init(name: "Kick drum", colour: 1), "page: its name, on one line, and colour")
    same(sq("strip") { $0.layer = 0; $0.strip = 7; $0.name = "Mains" }, nil, "page: strip 8 can be named"); same(b.layout.labels["lr"]?.name, "Mains", "page: and it's LR's name")
    same(sq("layerName") { $0.layer = 1; $0.text = String(repeating: "x", count: 500) }, nil, "page: a long name"); same(b.layout.layers[1].name.count, 40, "page: is cut")
    let before = b.configuration
    for (why, bad) in [("another mixer", .init(what: "strip", mixer: "cq", layer: 0, strip: 0, channel: "ip2")), ("no mixer", .init(what: "restore")),
                       ("no such channel", .init(what: "strip", mixer: "sq", layer: 0, strip: 0, channel: "ip99", name: "No")), ("no such bus", .init(what: "strip", mixer: "sq", layer: 0, strip: 0, bus: "aux99")),
                       ("strip 8 is kept", .init(what: "strip", mixer: "sq", layer: 0, strip: 7, channel: "ip2")), ("no such colour", .init(what: "strip", mixer: "sq", layer: 0, strip: 0, name: "No", colour: 8)),
                       ("no such strip", .init(what: "strip", mixer: "sq", layer: 0, strip: 8, channel: "ip2")), ("no such layer", .init(what: "strip", mixer: "sq", layer: -1, strip: 0, channel: "ip2")),
                       ("no such layer", .init(what: "layerName", mixer: "sq", text: "x", layer: 8)), ("MIDI channel", .init(what: "midiChannel", mixer: "sq", number: 17)), ("fader law", .init(what: "faderLaw", mixer: "sq", text: "log")),
                       ("on or off", .init(what: "softKeys", mixer: "sq")), ("mixer", .init(what: "mixer", text: "x32")), ("a port that isn't there", .init(what: "extenderPort", text: "Nope")),
                       ("nothing it knows", .init(what: "volume", mixer: "sq", number: 11)), ("a configuration that isn't there", .init(what: "removeConfiguration", name: "../config"))] as [(String, SettingsPage.Change)] {
        same(make(bad), .changeRefused, "page: refused, \(why)")
    }
    same(sq("address") { $0.text = "10.0.0" }, .badAddress, "page: a bad address is MS-204")
    same(b.configuration, before, "page: and none of that changed anything")
    same(sq("midiChannel") { $0.number = 16 }, nil, "page: MIDI channel"); same(b.midiChannel, 16, "page: MIDI channel 16")
    same(sq("faderLaw") { $0.text = "audio" }, nil, "page: fader law"); same(b.faderLaw, .audio, "page: audio taper")
    same(sq("faderLaw") { $0.text = "automatic" }, nil, "page: fader law back"); same(b.faderLaw, nil, "page: automatic")
    check(page.state().needsTouch && b.controller.needsTouch, "page: faders need a touch at first")
    same(sq("needsTouch") { $0.on = false }, nil, "page: faders without touch"); check(!page.state().needsTouch && !b.controller.needsTouch, "page: at once")
    same(sq("needsTouch") { _ in }, .changeRefused, "page: on or off"); _ = sq("needsTouch") { $0.on = true }
    // Pause Mixer Link, Live Monitor and Show Lock
    check(!page.state().paused && !page.state().showLocked, "page: unpaused and unlocked at start")
    same(make(.init(what: "pauseMixer", on: true)), nil, "page: pause mixer link"); check(page.state().paused && b.mixerPaused && b.controller.mixerPaused, "page: paused")
    same(make(.init(what: "pauseMixer", on: false)), nil, "page: resume mixer link"); check(!page.state().paused && !b.mixerPaused, "page: resumed")
    same(make(.init(what: "pauseMixer")), .changeRefused, "page: pauseMixer needs on or off")
    same(make(.init(what: "showLock")), .changeRefused, "page: showLock needs on or off")
    check(!page.monitorState(advanced: false).events.isEmpty, "page: Live Monitor has events")
    same(make(.init(what: "showLock", on: true)), nil, "page: Show Lock on"); check(page.state().showLocked && b.showLocked && b.controller.showLocked, "page: locked")
    for (why, blocked) in [
        ("pause while locked", SettingsPage.Change(what: "pauseMixer", on: true)),
        ("format while locked", .init(what: "mixer", text: "cq")),
        ("address while locked", .init(what: "address", mixer: "sq", text: "10.0.0.9")),
        ("needsTouch while locked", .init(what: "needsTouch", on: false)),
        ("strip while locked", .init(what: "strip", mixer: "sq", layer: 0, strip: 0, channel: "ip5")),
        ("restore while locked", .init(what: "restore", mixer: "sq")),
        ("load config while locked", .init(what: "loadConfiguration", name: "Any")),
        ("remove config while locked", .init(what: "removeConfiguration", name: "Any"))
    ] as [(String, SettingsPage.Change)] {
        same(make(blocked), .changeRefused, "page: Show Lock refuses \(why)")
    }
    same(make(.init(what: "reconnect")), nil, "page: Show Lock still allows Reconnect")
    same(make(.init(what: "resend")), nil, "page: Show Lock still allows Resend")
    same(make(.init(what: "clearMonitor")), nil, "page: Show Lock still allows Clear Monitor")
    same(page.monitorState(advanced: true).events, [], "page: Clear Monitor emptied events")
    // Unlock, pause, lock, then verify Resume is STILL allowed while locked!
    same(make(.init(what: "showLock", on: false)), nil, "page: Show Lock off")
    same(make(.init(what: "pauseMixer", on: true)), nil, "page: paused while unlocked")
    same(make(.init(what: "showLock", on: true)), nil, "page: locked while paused")
    same(make(.init(what: "pauseMixer", on: false)), nil, "page: Resume is allowed even under Show Lock")
    check(!b.mixerPaused, "page: resumed under Show Lock")
    same(make(.init(what: "showLock", on: false)), nil, "page: unlocked again")
    same(sq("showsMeters") { $0.on = false }, nil, "page: meters"); check(!b.showsMeters, "page: meters off")
    same(sq("softKeys") { $0.on = true }, nil, "page: SoftKeys"); check(b.layout.soloPressesSoftKeys, "page: SoftKeys on")
    same(sq("keepLR") { $0.on = false; $0.number = 0 }, nil, "page: strip 8 free"); check(!b.layout.keepLROnStrip8 && b.layout.layers[0].strips[2] == "ip9", "page: my layers stay")
    same(sq("keepLR") { $0.on = true; $0.number = 1 }, nil, "page: strip 8 kept"); check(b.layout.keepLROnStrip8 && b.layout.hasStandardLayers(for: .sq), "page: dealt out again")
    same(b.layout.labels["ip9"]?.name, "Kick drum", "page: names stay")
    same(sq("follow") { $0.on = true }, nil, "page: Use SQ Layers"); check(b.layout.followsMixer && page.state().follow && !page.state().followsMixer, "page: wanted, not heard yet")
    same(page.state().words.followNote, Layout.followWaiting, "page: and says so")
    b.controller.layersHeard([(1...32).map { "ip\($0)" }] + Array(repeating: Array(repeating: "", count: 32), count: 5))
    check(page.state().followsMixer && page.state().layerTitles.first == "A: faders 1-7" && page.state().layerHeads.last == "F", "page: the SQ's layers")
    same(sq("strip") { $0.layer = 1; $0.strip = 0; $0.channel = "ip2" }, .changeRefused, "page: which can't be changed here")
    same(sq("layerName") { $0.layer = 0; $0.text = "x" }, .changeRefused, "page: or renamed")
    same(sq("strip") { $0.layer = 1; $0.strip = 0; $0.name = "Tom" }, nil, "page: but a name can"); same(b.layout.labels["ip8"]?.name, "Tom", "page: strip 1 of the second part is Ip 8")
    same(make(.init(what: "follow", mixer: "cq", on: true)), .changeRefused, "page: not on a CQ")
    let unstolen = b.layout
    check(page.state().steal?.contains("into this app's layers 1-5") == true, "page: what stealing them would do")
    same(sq("steal"), nil, "page: Steal SQ Layers"); check(!b.layout.followsMixer && !page.state().followsMixer, "page: then they're the app's own")
    same(page.state().layers.map(\.name).prefix(6), ["SQ A", "SQ A 2", "SQ A 3", "SQ A 4", "SQ A 5", "Custom"], "page: by the SQ's letters"); same(b.configuration.sq.layout.layers, b.layout.layers, "page: and saved")
    b.layout = unstolen
    same(sq("follow") { $0.on = false }, nil, "page: off again"); check(!page.state().followsMixer && page.state().layers == b.layout.layers, "page: the app's own layers")
    b.controller.layersHeard([]); same(page.state().steal, nil, "page: nothing to steal"); same(sq("steal"), .changeRefused, "page: so it can't")
    func job(_ key: String) -> String? { page.state().jobs.first { $0.key == key }?.job }
    same(page.state().jobs.count, 6, "page: Buttons and Knobs, press and hold of SELECT, a knob and REC"); same(job("select hold"), "sends", "page: holding SELECT puts its bus's sends on the faders")
    same(sq("job") { $0.text = "knob press"; $0.job = "spill" }, nil, "page: a knob press spills"); same(b.layout.jobs, ["knob press": "spill"], "page: and it's kept")
    same(job("knob press"), "spill", "page: and shown"); same(b.controller.layout.job(Gesture(.knob, held: false), on: .sq), .spill, "page: and used")
    func pages(_ set: String) -> SettingsPage.PagesRow? { page.state().channelPages.first { $0.set == set } }
    same(pages("input")?.pages.count, 3, "page: an input's channel pages"); same(pages("mix")?.standard, true, "page: auxes and LR have their own"); check(pages("input")?.choices.contains { $0.id == "compGain" } == true && pages("input")?.choices.contains { $0.id == "g31" } == false, "page: with what an input has")
    same(sq("pageKnob") { $0.text = "input"; $0.number = 1; $0.strip = 6; $0.name = "compGain" }, nil, "page: a knob gets another setting"); same(pages("input")?.pages[1].knobs.last, "compGain", "page: and shows it"); same(pages("input")?.standard, false, "page: not the standard ones now")
    same(b.configuration.sq.layout.pages["input"]?[1].knobs.last, "compGain", "page: and it's saved")
    same(sq("pageAdd") { $0.text = "input"; $0.number = 0 }, nil, "page: a new page"); same(pages("input")?.pages.map(\.name), ["main settings", "New page", "high-pass and gate", "compressor"], "page: after the one shown")
    same(sq("pageName") { $0.text = "input"; $0.number = 1; $0.name = "Vocals" }, nil, "page: named"); same(pages("input")?.pages[1].name, "Vocals", "page: as typed")
    same(sq("pageRemove") { $0.text = "input"; $0.number = 2 }, nil, "page: one removed"); same(pages("input")?.pages.map(\.name), ["main settings", "Vocals", "compressor"], "page: and gone")
    for (why, bad) in [("an input has no graphic EQ", SettingsPage.Change(what: "pageKnob", mixer: "sq", text: "input", number: 0, strip: 0, name: "g31")), ("knob 9", .init(what: "pageKnob", mixer: "sq", text: "input", number: 0, strip: 7, name: "hpf")),
                       ("page 9", .init(what: "pageName", mixer: "sq", text: "input", number: 8, name: "x")), ("no such channels", .init(what: "pageAdd", mixer: "sq", text: "dca", number: 0)), ("no page", .init(what: "pageRemove", mixer: "sq", text: "mix"))] {
        same(make(bad), .changeRefused, "page: refuses \(why)")
    }
    same(sq("standardPages") { $0.text = "input" }, nil, "page: the standard pages again"); check(b.layout.pages.isEmpty && pages("input")?.standard == true, "page: as they were")
    same(sq("job") { $0.text = "mute press"; $0.job = "spill" }, .changeRefused, "page: MUTE always mutes")
    same(sq("job") { $0.text = "knob press"; $0.job = "dance" }, .changeRefused, "page: no such job")
    same(make(.init(what: "job", mixer: "cq", text: "select press", job: "select")), .changeRefused, "page: not for another mixer")
    same(sq("job") { $0.text = "rec hold"; $0.job = "open" }, nil, "page: holding REC opens a channel")
    same(sq("job") { $0.text = "knob press"; $0.job = "centrePan" }, nil, "page: back to the standard"); same(b.layout.jobs, ["rec hold": "open"], "page: which isn't kept as a change")
    same(sq("standardJobs"), nil, "page: all standard"); same(b.layout.jobs, [:], "page: nothing changed")

    // Inputs 1 and 2 become a stereo pair on the mixer. Only what's in use changes, never what's saved.
    func second() -> [String] { [b.layout.layers[0].strips[1], b.configuration.sq.layout.layers[0].strips[1]] }
    b.controller.pairsHeard([2]); same(second(), ["ip3", "ip2"], "pairs: on one strip, and saved as before")
    check(page.state().standardLayers && page.state().layers[0].name == "Ip 1-8", "pairs: the page shows them, still as the standard layers")
    same(sq("strip") { $0.layer = 7; $0.strip = 0; $0.channel = "grp1" }, nil, "pairs: a strip on another layer"); same(second(), ["ip3", "ip2"], "pairs: leaves the inputs alone")
    check(!page.state().standardLayers && b.configuration.sq.layout.layers[7].strips[0] == "grp1", "pairs: and is saved")
    let mine = b.configuration; same(sq("restore"), nil, "pairs: restored"); check(page.state().standardLayers && second() == ["ip3", "ip2"], "pairs: to one strip each")
    b.use(mine); check(second() == ["ip3", "ip2"] && b.layout.layers[7].strips[0] == "grp1", "pairs: a loaded configuration is dealt out too")
    same(sq("strip") { $0.layer = 0; $0.strip = 0; $0.channel = "ip20" }, nil, "pairs: a strip picked by hand"); same(second(), ["ip3", "ip3"], "pairs: keeps that layer as it was seen")
    same(sq("restore"), nil, "pairs: restored again"); b.controller.pairsHeard([]); same(second(), ["ip2", "ip2"], "pairs: split again")

    // Configurations: save, change, load, and nothing lost on the way.
    let c = page.saved
    same(sq("address") { $0.text = "127.0.0.1" }, nil, "page: address")
    same(make(.init(what: "saveConfiguration", name: " Wed/ding ")), nil, "configurations: saved"); same(c.list.map(\.name), ["Wed-ding"], "configurations: under a name a file can have")
    same(c.current, "Wed-ding", "configurations: it's the one in use"); check(!c.isChanged, "configurations: not changed yet")
    same(make(.init(what: "saveConfiguration", name: " /. ")) == nil, true, "configurations: any name with something left"); same(make(.init(what: "removeConfiguration", name: "-.")), nil, "configurations: deleted")
    same(make(.init(what: "saveConfiguration", name: "...")), .configurationNotSaved, "configurations: no name is MS-505")
    same(make(.init(what: "loadConfiguration", name: "Wed-ding")), nil, "configurations: loading what's already there"); same(c.list.map(\.name), ["Wed-ding"], "configurations: keeps nothing extra")
    let wedding = b.configuration
    same(sq("strip") { $0.layer = 3; $0.strip = 1; $0.channel = "dca2" }, nil, "page: another strip"); check(c.isChanged, "configurations: changed since")
    same(make(.init(what: "mixer", text: "sqrack")), nil, "page: an SQ-Rack"); check(b.mixer == .sq && b.format == .sqRack && b.controller.sqIsRack, "page: the same SQ, as a rack")
    same(b.configuration.sqRack, true, "configurations: a rack is saved as one")
    same(make(.init(what: "mixer", text: "sq")), nil, "page: an SQ with faders"); check(b.format == .sq && !b.controller.sqIsRack && b.configuration.sqRack == nil, "page: not a rack, and left out of the setup again")
    same(make(.init(what: "mixer", text: "sq-rack")), .changeRefused, "page: no such format")
    same(make(.init(what: "mixer", text: "cq")), nil, "page: the CQ"); same(b.mixer, .cq, "page: switched")
    same(make(.init(what: "address", mixer: "cq", text: "127.0.0.2")), nil, "page: its address")
    let church = b.configuration
    check(church.sq.address == "127.0.0.1" && church.cq.address == "127.0.0.2" && church.sq.layout.layers[3].strips[1] == "dca2", "configurations: both mixers are in it")
    same(make(.init(what: "loadConfiguration", name: "Wed-ding")), nil, "configurations: loaded"); same(b.configuration, wedding, "configurations: everything is back")
    check(b.mixer == .sq && b.controller.layout == wedding.sq.layout && b.controller.midiChannel == 16, "configurations: and in use")
    same(c.list.last?.name, Configurations.before, "configurations: what wasn't saved was kept")
    same(make(.init(what: "loadConfiguration", name: Configurations.before)), nil, "configurations: going back"); same(b.configuration, church, "configurations: to exactly that")
    same(c.current, nil, "configurations: which has no name")
    same(make(.init(what: "loadConfiguration", name: "Nope")), .configurationUnreadable, "configurations: one that isn't there is MS-506"); same(b.configuration, church, "configurations: and changes nothing")
    let file = String(decoding: try wedding.data, as: UTF8.self)
    same(make(.init(what: "openConfiguration", text: file, name: "Wed-ding")), nil, "configurations: the same file again"); same(c.list.count, 2, "configurations: isn't kept twice"); same(b.configuration, wedding, "configurations: opened")
    same(make(.init(what: "openConfiguration", text: String(decoding: try church.data, as: UTF8.self), name: "Wed-ding")), nil, "configurations: another file with that name"); same(c.current, "Wed-ding 2", "configurations: gets its own")
    for bad in ["", "{}", "[]", "{\"format\": 2}", file.replacingOccurrences(of: "\"sq\"", with: "\"qu\""), file.replacingOccurrences(of: ": 16", with: ": 99")] {
        same(make(.init(what: "openConfiguration", text: bad, name: "Bad")), .configurationUnreadable, "configurations: \(bad.prefix(20)) is refused")
    }
    check(!c.has("Bad") && b.configuration == church, "configurations: and not kept")

    // Partial configuration loading and opening over SettingsPage
    same(make(.init(what: "loadConfiguration", name: "Wed-ding")), nil, "partial: baseline load Wed-ding")
    var pLayers = b.layout
    pLayers.layers[0].name = "Live One"
    pLayers.jobs = ["rec hold": "spill"]
    pLayers.pages = ["input": [ChannelPage(name: "LivePg", knobs: ["comp", "", "", "", "", "", ""])]]
    pLayers.buses[0] = "aux4"
    pLayers.labels["ip1"] = .init(name: "LiveVox", colour: 3)
    pLayers.soloPressesSoftKeys = true
    b.layout = pLayers
    let beforePartial = b.configuration
    let savedCountBefore = c.list.count
    same(make(.init(what: "loadConfiguration", name: "Wed-ding", parts: ["layers"])), nil, "partial: load only layers")
    same(b.layout.layers[0].name, wedding.sq.layout.layers[0].name, "partial: layer name came from Wed-ding")
    same(b.layout.jobs, ["rec hold": "spill"], "partial: jobs kept")
    same(b.layout.pages["input"]?.first?.name, "LivePg", "partial: pages kept")
    same(b.layout.buses[0], "aux4", "partial: buses kept")
    same(b.layout.labels["ip1"]?.name, "LiveVox", "partial: labels kept")
    check(b.layout.soloPressesSoftKeys, "partial: softKeys kept")
    same(c.current, "Wed-ding", "partial: active configuration stays Wed-ding")
    check(c.isChanged, "partial: active configuration marked changed")
    same(make(.init(what: "loadConfiguration", name: Configurations.before)), nil, "partial: restore Before last load")
    same(b.configuration, beforePartial, "partial: Before last load captured pre-partial state")

    same(make(.init(what: "loadConfiguration", name: "Wed-ding", parts: ["jobs", "pages"])), nil, "partial: load jobs and pages")
    same(b.layout.jobs, wedding.sq.layout.jobs, "partial: jobs updated")
    same(b.layout.pages, wedding.sq.layout.pages, "partial: pages updated")
    same(b.layout.layers[0].name, "Live One", "partial: layers untouched")

    same(make(.init(what: "loadConfiguration", name: "Wed-ding", parts: ["buses", "labels", "options"])), nil, "partial: load buses, labels, options")
    same(b.layout.buses, wedding.sq.layout.buses, "partial: buses updated")
    same(b.layout.labels, wedding.sq.layout.labels, "partial: labels updated")
    same(b.layout.soloPressesSoftKeys, wedding.sq.layout.soloPressesSoftKeys, "partial: options updated")
    same(b.layout.layers[0].name, "Live One", "partial: layers still untouched")

    let listCountBeforeOpen = c.list.count
    var fileCfg = wedding
    fileCfg.sq.layout.pages = ["input": [ChannelPage(name: "FilePg", knobs: ["hpf", "", "", "", "", "", ""])]]
    fileCfg.sq.layout.layers[0].name = "File Layer"
    let fileCfgText = String(decoding: try fileCfg.data, as: UTF8.self)
    same(make(.init(what: "openConfiguration", text: fileCfgText, name: "ImportedOnlyPages", parts: ["pages"])), nil, "partial: open pages from file")
    same(b.layout.pages["input"]?.first?.name, "FilePg", "partial: file pages applied")
    same(b.layout.layers[0].name, "Live One", "partial: file layers ignored")
    check(!c.has("ImportedOnlyPages") && c.list.count == listCountBeforeOpen, "partial: open from file did not add a copy")

    same(make(.init(what: "loadConfiguration", name: "Wed-ding", parts: [])), .changeRefused, "partial: empty parts refused")
    same(make(.init(what: "loadConfiguration", name: "Wed-ding", parts: ["nope"])), .changeRefused, "partial: unknown part refused")
    same(make(.init(what: "showLock", on: true)), nil, "partial: Show Lock on")
    same(make(.init(what: "loadConfiguration", name: "Wed-ding", parts: ["layers"])), .changeRefused, "partial: Show Lock blocks partial load")
    same(make(.init(what: "openConfiguration", text: fileCfgText, name: "X", parts: ["pages"])), .changeRefused, "partial: Show Lock blocks partial open")
    same(make(.init(what: "showLock", on: false)), nil, "partial: Show Lock off")

    // Re-load church so subsequent restart assertions match original flow.
    same(make(.init(what: "openConfiguration", text: String(decoding: try church.data, as: UTF8.self), name: "Wed-ding")), nil, "partial: restore church as Wed-ding 2")
    check(savedCountBefore >= 1, "partial: saved configs existed")

    // Mobile export Content-Disposition header
    same(WebServer.Response.attachmentHeader("Show.json"),
         "attachment; filename=\"Show.json\"; filename*=UTF-8''Show.json",
         "export header: plain ASCII")
    let cafeHeader = WebServer.Response.attachmentHeader("Café 100%.json")
    same(cafeHeader,
         "attachment; filename=\"Caf_ 100%.json\"; filename*=UTF-8''Caf%C3%A9%20100%25.json",
         "export header: UTF-8 accented name")
    let nastyHeader = WebServer.Response.attachmentHeader("Bad\r\n\"Name\\1.json")
    check(!nastyHeader.contains("\r") && !nastyHeader.contains("\n") && nastyHeader.contains("filename=\"Bad_Name_1.json\""),
          "export header: strips control chars and escapes quotes/backslashes")
    SafeFile.finish()
    let again = Bridge(FileSettings()), later = Configurations(again); later.refresh(); wait(2) { !later.list.isEmpty }
    same(again.configuration, church, "configurations: still there after a restart"); same(later.current, "Wed-ding 2", "configurations: and which one it is"); check(!later.isChanged, "configurations: unchanged")
    try? FileManager.default.removeItem(at: Configurations.file("Wed-ding 2", c.folder)); c.refresh(); wait(2) { c.current == nil }
    same(c.current, nil, "configurations: a deleted one isn't in use")
    let state = try JSONEncoder().encode(page.state()); check(state.count < 60000, "page: \(state.count) bytes")
    let began = Date(); for _ in 0..<100 { _ = page.state() }
    print(String(format: "  the page's look at the settings: %.2f ms", Date().timeIntervalSince(began) * 10))
    b.stop()

    // The network side of it.
    for (host, ours) in [("mixingsurface.local", true), ("mixingsurface.local:8080", true), ("192.168.1.9", true), ("raspberrypi", true), ("localhost:80", true), ("mixer.lan", true),
                         ("evil.example", false), ("evil.example:80", false), ("192.168.1.9.evil.example", false), ("local.evil", false), ("", false), (":80", false)] { same(SettingsPage.isOurs(host: host), ours, "page: host “\(host)”") }
    func read(_ s: String) -> String {
        switch WebServer.read(Array(s.utf8)) { case .more: return "more"; case .refused(let r): return "\(r.status)"; case .request(let r): return "\(r.method) \(r.path) \(r.body.count)" }
    }
    for (asked, want) in [("GET / HTTP/1.1\r\nHost: a\r\n\r\n", "GET / 0"), ("GET /state?x=1 HTTP/1.1\r\n\r\n", "GET /state 0"), ("GET / HTTP/1.1\r\nHost: a\r\n", "more"), ("", "more"),
                          ("POST /change HTTP/1.1\r\nContent-Length: 4\r\n\r\nabcd", "POST /change 4"), ("POST /change HTTP/1.1\r\nContent-Length: 4\r\n\r\nabc", "more"),
                          ("POST / HTTP/1.1\r\nContent-Length: 65537\r\n\r\n", "413"), ("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n", "400"), ("POST / HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n", "400"),
                          ("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n", "411"), ("GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", "400"), ("GET http://a/ HTTP/1.1\r\n\r\n", "400"),
                          ("hello\r\n\r\n", "400"), ("GET / HTTP/1.1\r\nnonsense\r\n\r\n", "400"), (String(repeating: "x", count: 9000), "431"), ("\r\n\r\n", "400")] { same(read(asked), want, "web: \(asked.prefix(40))") }
} catch { check(false, "page: \(error)") }

let hints = ErrorCode.allCases.filter { !$0.rawValue.hasPrefix("MS-1") && $0 != .localNetworkDenied }
for c in hints { for w in ["this Mac", "the Mac", "in the menu", "~/Library", "Settings…", "macOS", "CoreMIDI"] where (c.summary + c.hint).contains(w) { check(false, "\(c.rawValue) talks about “\(w)” on a Raspberry Pi") } }
try? FileManager.default.removeItem(at: folder)
if failures > 0 { print(logged) }
print("Raspberry Pi parts: \(failures == 0 ? "ok" : "\(failures) FAILED")")
exit(failures == 0 ? 0 : 1)
