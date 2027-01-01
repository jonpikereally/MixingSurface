import Foundation

/// The logic between the Extender and the mixer. No networking, MIDI or clock in
/// here: everything goes through closures, so the tests can drive it.
///
/// The rule that keeps it safe at a gig: the mixer is always right. A fader
/// only sends once the mixer has told us that level, and only while a finger
/// is on it. Connecting, changing layer or changing bus never sends a level.
final class Controller {
    var toMixer: (_ bytes: [UInt8], _ key: String?) -> Void = { _, _ in }
    var toDMix: ((Param, Int) -> [UInt8]?)?
    var onWatchChange: (([Param], [Channel]) -> Void)?
    var toSurface: (_ bytes: [UInt8], _ key: String) -> Void = { _, _ in }
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var onChange: () -> Void = {}
    var onPaint: ([StripView]) -> Void = { _ in }
    var onScene: () -> Void = {}
    var activity: ActivityLog?
    /// True while the user paused the mixer link on purpose (freeing the mixer's MIDI port).
    var mixerPaused = false { didSet { if mixerPaused != oldValue { paint(); onChange() } } }
    /// True while Show Lock is on: blocks hardware REC 7+8 Steal SQ Layers during a gig.
    var showLocked = false
    /// Last scene recalled over MIDI (1-based on SQ), cleared on disconnect.
    private(set) var currentScene: Int?
    private var sceneBank = 0
    private var lastWatchParams: [Param] = []
    private var lastWatchChannels: [Channel] = []
    private var noTouchLogged: [Int: TimeInterval] = [:]
    private var offlineFaderLogged: [Int: TimeInterval] = [:]
    /// By channel id, read from the mixer. What's set in Settings wins.
    var mixerLabels: [String: Layout.Label] = [:] { didSet { if mixerLabels != oldValue { paint() } } }

    /// Switches a channel's solo (PAFL / Listen) on the mixer; false if it can't.
    var toSolo: (Channel, Bool) -> Bool = { _, _ in false }
    /// Channel ids currently soloed. On an SQ the mixer doesn't say which were
    /// already on; on a CQ packet 0A sends the full live set 25 times a second.
    private(set) var solos: Set<String> = []
    /// CQ: channels we just toggled, so an older 0A packet in flight doesn't flicker the LED.
    private var soloHeld: [String: TimeInterval] = [:]

    /// Selects a channel on the mixer as the Sel key of a strip (0 is the first)
    /// would; false if it can't. The SQ goes by the strip (`SQLayerGuess`).
    var toSelect: (Channel, Int) -> Bool = { _, _ in false }
    /// The channel the mixer says is selected. Nil until it has said.
    private(set) var selected: Channel?
    /// SQ: which of its layers it may be showing, which decides what its Sel
    /// message can select.
    private(set) var sqLayers = SQLayerGuess()
    /// An SQ-Rack: no faders or layer keys, so its layer may be moved to select
    /// a channel. Never an SQ with faders, which would move under someone's hands.
    var sqIsRack = false
    /// SQ: shows one of its layers (0 is A), as its layer key would; false if it can't.
    var toShowLayer: (Int) -> Bool = { _ in false }
    /// Our select, until the mixer answers with what it selected.
    private var selectAsked: SelectAsked?
    private struct SelectAsked { let channel: Channel, strip: Int, before: Channel?, at: TimeInterval, again: Bool, tell: Bool }
    enum MixerSelect { case sent, notOnLayer, cant }
    /// When SELECT, a knob or REC was pressed on a strip, while it may still be
    /// held long enough for its other job (`Jobs.swift`).
    private var downAt: [Down: TimeInterval] = [:]
    private struct Down: Hashable { let button: StripButton, strip: Int }

    /// Changes one of a channel's settings on the mixer; false if it can't.
    var toSet: (MixerControl, Channel, Int) -> Bool = { _, _, _ in false }
    /// By channel id, from the mixer. Empty when it isn't telling us.
    private(set) var settings: [String: [MixerControl: Int]] = [:]
    /// What we just changed: snapshots may still be older than that.
    private var settingHeld: [String: TimeInterval] = [:]
    /// The channel whose settings are on the knobs. Faders and buttons don't change.
    private(set) var opened: Channel? { didSet { if opened != oldValue { blinkSince = now() } } }
    /// Which of its `pages` is on the knobs.
    private(set) var page = 0
    private var pageTurned = -TimeInterval.infinity
    /// What each EQ band's knob turns: 0 is gain, then frequency, then width.
    private var bandPart: [Int: Int] = [:]
    /// Knobs turned a moment ago show their value even if what they set is off.
    private var justTurned: [Int: TimeInterval] = [:]
    /// With a channel open: when each EQ band's knob was pressed, until it's let go, turned or held long enough.
    private var knobDown: [Int: TimeInterval] = [:]
    static let holdTime: TimeInterval = 0.5

    enum KnobJob {
        case back
        /// A press switches `on`.
        case dynamics([String], on: MixerControl, value: MixerControl)
        /// Part of something that has its switch on another knob.
        case detail([String], on: MixerControl, value: MixerControl)
        /// A press moves on to the next of these.
        case band(String, [MixerControl])
        /// Only a switch.
        case onOff([String], MixerControl)
        case empty
    }
    typealias Page = (title: String, knobs: [KnobJob])
    /// The open channel's pages, leaving out what this mixer doesn't have.
    var pageInfo: (page: Int, count: Int, title: String)? {
        guard opened != nil else { return nil }
        let p = pages
        guard p.indices.contains(page) else { return nil }
        return (page + 1, p.count, p[page].title)
    }
    /// As chosen in Settings. Pages with nothing on them are left out, but knob 1 always has its way back.
    private var pages: [Page] {
        guard let c = opened else { return [] }
        let has = Set(MixerControl.list(for: c, on: model))
        let all = layout.channelPages(PageSet(c), on: model).map { p -> Page in
            (p.name, [.back] + p.knobs.map { id in
                guard let item = KnobItem.find(id), has.contains(item.control) else { return .empty }
                let labels = item.labels(clashes: item.twin.map(p.knobs.contains) ?? false)
                switch item.job {
                case .dynamics(let on, let value): return .dynamics(labels, on: on, value: value)
                case .detail(let on): return .detail(labels, on: on, value: item.control)
                case .band(let parts): return .band(labels[0], parts)
                case .onOff: return .onOff(labels, item.control)
                }
            })
        }.filter { $0.knobs.dropFirst().contains { if case .empty = $0 { return false }; return true } }
        return all.isEmpty ? [("nothing chosen", [.back])] : all
    }
    private func job(_ i: Int) -> KnobJob {
        let p = pages
        return p.indices.contains(page) && p[page].knobs.indices.contains(i) ? p[page].knobs[i] : .empty
    }

    /// How many auxes the mixer is set up to have, once it has said.
    var mixerAuxes: Int?
    /// SQ inputs that are the right half of a stereo pair, once it has said.
    private(set) var rightHalves: Set<Int> = []
    func pairsHeard(_ rights: Set<Int>) {
        guard rights != rightHalves else { return }
        let l = layout.dealt(from: rightHalves, to: rights, on: model)
        rightHalves = rights
        if l != layout { layout = l } else { jobsChanged() }
    }
    /// A right half does nothing by itself, so a strip given one gets the pair.
    private func whole(_ c: Channel) -> Channel {
        if case .input(let n) = c, rightHalves.contains(n) { return .input(n - 1) }
        return c
    }

    /// As much of one of the mixer's own layers as fits the Extender.
    struct Part: Equatable { let layer, number: Int, strips: Layout.Layer }
    /// The SQ's layers A to F by strip, once it has sent them.
    private(set) var mixerLayers: [[String]] = []
    /// The layer key last pressed on it. It doesn't say until one is.
    private var mixerLayer: Int?
    /// Empty while the app's own layers are in use.
    private var parts: [Part] = []
    var followsMixer: Bool { !parts.isEmpty }
    /// What `layer` counts through: the app's own layers, or the mixer's in parts.
    private(set) var layers: [Layout.Layer] = Layout.standard(.sq).layers
    /// 1 to 8, or the mixer's letter.
    func layerHead(_ n: Int) -> String { followsMixer && parts.indices.contains(n) ? Self.letter(parts[n].layer) : "\(n + 1)" }
    func layerTitle(_ n: Int) -> String { layers.indices.contains(n) ? "\(layerHead(n)): \(layers[n].name)" : "" }
    private static func letter(_ l: Int) -> String { String(UnicodeScalar(UInt8(65 + l))) }
    func channel(layer n: Int, strip: Int) -> Channel? { layout.channel(layer: n, strip: strip, on: model, of: layers) }

    func layersHeard(_ heard: [[String]]) {
        guard heard != mixerLayers else { return }
        mixerLayers = heard
        if layout.followsMixer { dealLayers(); jobsChanged() }
    }
    func layerKeyHeard(_ n: Int) {
        mixerLayer = n
        sqLayers.layerKey(n)
        guard followsMixer, parts[layer].layer != n, let i = parts.firstIndex(where: { $0.layer == n }) else { return }
        show(layer: i)
    }

    /// Works out `layers` again, and stays on the same one if it's still there.
    private func dealLayers() {
        let was = parts.indices.contains(layer) ? parts[layer] : nil, n = layout.keepLROnStrip8 ? MCU.strips - 1 : MCU.strips
        parts = !layout.followsMixer ? [] : mixerLayers.enumerated().flatMap { l, strips -> [Part] in
            let used = (strips.lastIndex { !$0.isEmpty } ?? -1) + 1
            return stride(from: 0, to: max(used, 1), by: n).map { first in
                let some = strips[first..<min(first + n, used)], last = first + some.count
                let name = used == 0 ? "empty" : some.count == 1 ? "fader \(last)" : "faders \(first + 1)-\(last)"
                return Part(layer: l, number: first / n, strips: .init(name: name, strips: some + Array(repeating: "", count: MCU.strips - some.count)))
            }
        }
        layers = parts.isEmpty ? layout.layers : parts.map(\.strips)
        if !parts.isEmpty {
            layer = parts.firstIndex { $0.layer == was?.layer && $0.number == was?.number }
                ?? parts.firstIndex { $0.layer == was?.layer ?? mixerLayer ?? 0 } ?? 0
        } else if was != nil { layer = 0 }
    }

    /// Pick the layer (REC unless changed): strips 1-8 pick a layer. With the mixer's layers 1-6 are A to F, and 7 and 8 go back and on along one.
    private static let back = 6, on = 7
    private func layerFor(rec i: Int) -> Int? {
        guard followsMixer else { return layers.indices.contains(i) ? i : nil }
        guard i == Self.back || i == Self.on else { return parts.firstIndex { $0.layer == i } }
        let n = layer + (i == Self.on ? 1 : -1)
        return parts.indices.contains(n) && parts[n].layer == parts[layer].layer ? n : nil
    }
    private func recLit(_ i: Int) -> Bool {
        guard layout.job(Gesture(.rec, held: false), on: model) == .layer || layout.job(Gesture(.rec, held: true), on: model) == .layer else { return false }
        guard followsMixer else { return i == layer }
        return i == Self.back || i == Self.on ? layerFor(rec: i) != nil : i == parts[layer].layer
    }
    /// Under REC on the screen: the layer it picks, or what else it does.
    func recTag(_ i: Int) -> String {
        let j = layout.job(Gesture(.rec, held: false), on: model)
        guard j == .layer else { return j.tag }
        return !followsMixer ? "L\(i + 1)" : i == Self.back ? "◀" : i == Self.on ? "▶" : Self.letter(i)
    }
    /// What pressing and holding the button on strip i do, for its tooltip on the screen.
    func hint(_ b: StripButton, _ i: Int) -> String {
        func what(_ j: StripJob) -> String {
            switch j {
            case .layer:
                guard followsMixer else { return "Layer \(layerTitle(i))" }
                return i == Self.back ? "Back along this layer" : i == Self.on ? "On along this layer" : "SQ layer \(Self.letter(i))"
            case .sends: return layout.bus(i, on: model).map { "Sends to \(name($0.master)) on the faders" } ?? "No sends bus for this strip"
            default: return j.title
            }
        }
        let press = layout.job(Gesture(b, held: false), on: model), hold = layout.job(Gesture(b, held: true), on: model)
        return hold == .nothing ? what(press) : "Click: \(what(press)). Hold: \(what(hold))."
    }
    /// One line saying what the knobs, REC and SELECT do.
    var jobsLine: String {
        StripButton.allCases.map { b in
            let press = layout.job(Gesture(b, held: false), on: model), hold = layout.job(Gesture(b, held: true), on: model)
            return "\(b.title) = \(press.title.lowercased())" + (hold == .nothing ? "" : ", hold = \(hold.title.lowercased())")
        }.joined(separator: " · ")
    }

    // MARK: Steal SQ Layers

    /// The SQ's layers as they'd be copied into the app's own, if there's anything on them.
    var stealable: StolenLayers? { model == .sq ? StolenLayers(wholeLayers, keepLR: layout.keepLROnStrip8) : nil }
    /// Saves the new layout as well as using it.
    var toKeep: ((Layout) -> Void)?
    /// While the Extender asks: SELECT 7 is yes and SELECT 8 is no.
    private var asking: (steal: StolenLayers, until: TimeInterval)?
    private static let yes = 6, no = 7
    static let askFor: TimeInterval = 10
    private var recDown: Set<Int> = []
    /// The layer before the first of REC 7 and 8 went down, which may have moved along it.
    private var layerBefore = 0

    func steal(_ s: StolenLayers) {
        let l = layout.taking(s)
        if let toKeep { toKeep(l) } else { layout = l }
        show(layer: 0)
        say("SQ layers\nnow on \(s.places)")
        activity?.record(.sys, .bridge, .status, "Stole SQ layers into \(s.places)")
        paint()
    }

    /// REC 7 and 8 together, with the SQ's layers in use and REC picking them.
    private func asksToSteal(_ i: Int, _ down: Bool) -> Bool {
        guard down else { recDown.remove(i); return false }
        if asking != nil { asking = nil; paint() }          // any REC is an answer: no
        if recDown.isDisjoint(with: [Self.back, Self.on]) { layerBefore = layer }
        recDown.insert(i)
        guard !showLocked, i == Self.back || i == Self.on, recDown.isSuperset(of: [Self.back, Self.on]), followsMixer, mixerOnline,
              layout.job(Gesture(.rec, held: false), on: model) == .layer else { return false }
        downAt = downAt.filter { $0.key.button != .rec }    // neither does anything else
        if layer != layerBefore { show(layer: layerBefore) }
        flash = nil
        if let s = stealable { asking = (s, now() + Self.askFor) } else { say("Nothing on the SQ's layers to steal") }
        paint()
        return true
    }
    private func answered(_ i: Int) -> Bool {
        guard let a = asking, i == Self.yes || i == Self.no else { return false }
        asking = nil
        if i == Self.yes { steal(a.steal) } else { say("Layers left as they were"); paint() }
        return true
    }

    /// Change it with `use(_:layout:)`.
    private(set) var model = MixerModel.sq
    var layout: Layout = .standard(.sq) {
        didSet {
            var same = oldValue
            same.pages = layout.pages
            if layout != same { layoutChanged() } else if layout != oldValue { pagesChanged() }
        }
    }
    var midiChannel = 1 { didSet { reader = NRPNReader(channel: midiChannel) } }
    /// Nil works it out from what the mixer sends.
    var lawChoice: FaderLaw? { didSet { updateLaw(); paint() } }
    /// Ignore fader messages from a fader nobody is touching. Off is for an Extender
    /// whose touch sensors fail: then a fader that moves by itself counts as touched
    /// until it has been still for a moment. The Extender doesn't report the moves
    /// its own motors make, so a move is a hand, or a bump.
    var needsTouch = true {
        didSet {
            guard needsTouch != oldValue else { return }
            if needsTouch { for i in loose.keys.sorted() { handle(.touch(i, false)) } }
            tellTouch()
        }
    }
    /// The faders that count as touched only because they moved, and when they last did.
    private var loose: [Int: TimeInterval] = [:]
    /// Where each fader was last said to be, by the Extender or to it.
    private var seat: [Int?] = Array(repeating: nil, count: MCU.strips)
    /// Until then a move nobody is felt making is ignored: the motor may be pushing
    /// against a hand, which must not set the level of the channel that just landed there.
    private var motorUntil = Array(repeating: -TimeInterval.infinity, count: MCU.strips)
    /// `looseRest` is short because the Extender pulls a fader it feels no finger on back
    /// to where it was last told, so it has to be told the new place soon.
    static let looseRest: TimeInterval = 0.15, fightRest: TimeInterval = 0.4, motorTime: TimeInterval = 0.7, looseStart = 100

    private(set) var layer = 0
    private(set) var bus: Bus? { didSet { blinkSince = now() } }
    /// The channel whose sends are spilled: strip n is its send to the bus set for strip n.
    private(set) var spilled: Channel?
    private var blinkSince: TimeInterval = 0
    private var blinked = false
    private(set) var mixerOnline = false
    private(set) var surfaceOnline = false
    private(set) var values: [Param: Int] = [:]
    /// Until a linear number turns up this stays on audio taper, whose numbers
    /// are lower for the same dB: guessing wrong can only come out quieter.
    private(set) var law: FaderLaw = .audio
    private(set) var lastHeard: TimeInterval = 0
    private(set) var askedSince: TimeInterval?

    private var received: [Param: Int] = [:]
    private var touched = Array(repeating: false, count: MCU.strips)
    /// The strip changed job under a finger: wait for it to lift.
    private var mustLift = Array(repeating: false, count: MCU.strips)
    private var softKeyDown = Array(repeating: false, count: MCU.strips)
    private var snapBack: [Int: TimeInterval] = [:]
    /// Parameters we just set: the mixer's older answers are ignored until then.
    private var held: [Param: TimeInterval] = [:]
    private var toAsk: [Param] = []
    private var nextRefresh: TimeInterval = 0
    private var notes: [Int: (text: String, until: TimeInterval)] = [:]
    private var flash: (text: String, until: TimeInterval)?
    private var painter = SurfacePainter()
    private var parser = MIDIParser()
    private var surfaceParser = MIDIParser()
    private var reader = NRPNReader(channel: 1)
    /// Highest meter step since the last tick, what was last sent, and clip lights to put out.
    private var peak = Array(repeating: 0, count: MCU.strips)
    private var metered = Array(repeating: 0, count: MCU.strips)
    private var clipped: [Int: TimeInterval] = [:]

    static let refreshEvery: TimeInterval = 2
    static let asksPerTick = 12
    static let holdFor: TimeInterval = 0.35

    struct Target: Equatable {
        let channel: Channel
        let level: Param, mute: Param
        let pan: Param?
    }

    func target(_ strip: Int) -> Target? {
        // A spilled channel's send to each bus, on a strip that's that bus for names, meters, MUTE's light and SOLO.
        if let c = spilled {
            guard let b = layout.bus(strip, on: model), let level = model.level(c, to: b) else { return nil }
            return Target(channel: b.master, level: level, mute: model.mute(b.master), pan: model.pan(c, to: b))
        }
        guard let c = channel(layer: layer, strip: strip).map(whole) else { return nil }
        // In sends mode the LR strip becomes the bus's own master.
        let (what, to) = c == .lr && bus != nil ? (bus?.master ?? c, nil) : (c, bus)
        guard let level = model.level(what, to: to) else { return nil }
        return Target(channel: what, level: level, mute: model.mute(what), pan: model.pan(what, to: to))
    }

    func name(_ c: Channel) -> String { layout.typedName(c) ?? mixerLabels[c.id]?.name.nonEmpty ?? model.defaultName(c) }
    func colour(_ c: Channel) -> Int { layout.pickedColour(c) ?? mixerLabels[c.id]?.colour ?? 7 }

    var surfaceModel: SurfaceModel = .xTouchExtender {
        didSet {
            guard surfaceModel != oldValue else { return }
            painter.model = surfaceModel
            painter.forget()
            tellTouch()
            if mixerOnline {
                toAsk = visible
                onWatchChange?(visible, visibleOpenableChannels)
            }
            paint()
        }
    }
    private var masterTouched = false
    private var masterMustLift = false
    private var masterSeat: Int?
    private var masterMotorUntil: TimeInterval = -TimeInterval.infinity
    private var masterSnapBack: TimeInterval?
    private var masterLoose: TimeInterval?

    /// Dedicated 9th Master fader target (Master LR, or the active sends bus master).
    var masterTarget: Target? {
        guard surfaceModel.hasMasterFader else { return nil }
        let ch: Channel = bus?.master ?? .lr
        guard let level = model.level(ch, to: nil) else { return nil }
        return Target(channel: ch, level: level, mute: model.mute(ch), pan: nil)
    }

    private var visible: [Param] {
        let t = (0..<MCU.strips).compactMap(target)
        var extra: [Param] = []
        if let mt = masterTarget { extra.append(mt.level); extra.append(mt.mute) }
        var seen = Set<Param>()
        return (t.map(\.level) + t.map(\.mute) + t.compactMap(\.pan) + extra).filter { seen.insert($0).inserted }
    }

    private var visibleOpenableChannels: [Channel] {
        var seen = Set<Channel>()
        var out: [Channel] = []
        for i in 0..<MCU.strips {
            if let c = target(i)?.channel, !MixerControl.list(for: c, on: model).isEmpty, seen.insert(c).inserted {
                out.append(c)
            }
        }
        return out
    }

    private func levelDB(_ raw: Int) -> Double {
        model == .dmix ? DMixFader.db(raw: raw) : Levels.db(raw: raw, law: law)
    }
    private func levelPosition(_ raw: Int) -> Int {
        model == .dmix ? DMixFader.position(raw: raw) : Levels.position(raw: raw, law: law)
    }
    private func levelRaw(position: Int) -> Int {
        model == .dmix ? DMixFader.raw(position: position) : Levels.raw(position: position, law: law)
    }

    // MARK: - Mixer

    /// Switch to another mixer. The link must be down, so nothing reaches the
    /// new mixer that was meant for the old one.
    func use(_ m: MixerModel, layout l: Layout) {
        mixerDisconnected()
        model = m
        bus = nil; spilled = nil; layer = 0; flash = nil
        currentScene = nil; sceneBank = 0; noTouchLogged = [:]; offlineFaderLogged = [:]
        mixerLayers = []; mixerLayer = nil; sqLayers = SQLayerGuess(); selectAsked = nil
        mixerLabels = [:]; mixerAuxes = nil; rightHalves = []; solos = []; soloHeld = [:]; settings = [:]; settingHeld = [:]
        law = .audio
        if l != layout { layout = l } else { layoutChanged() }
        updateLaw()
        paint()
    }

    func mixerConnected() {
        mixerOnline = true
        values = [:]; received = [:]; held = [:]
        parser.reset()
        reader = NRPNReader(channel: midiChannel)
        lastHeard = now(); askedSince = nil
        liftTouched()
        askVisible()
        paint(); onChange()
    }

    func mixerDisconnected() {
        guard mixerOnline else { return }
        mixerOnline = false
        values = [:]; received = [:]; held = [:]; toAsk = []
        lastWatchParams = []; lastWatchChannels = []
        askedSince = nil; opened = nil; knobDown = [:]; downAt = [:]; selected = nil; asking = nil
        currentScene = nil; sceneBank = 0; noTouchLogged = [:]; offlineFaderLogged = [:]
        sqLayers = SQLayerGuess(); selectAsked = nil              // it may change layer while we're away
        softKeyDown = Array(repeating: false, count: MCU.strips)
        paint(); onChange()
    }

    func mixerSent(_ bytes: [UInt8]) {
        guard mixerOnline else { return }
        var changed = false, sceneChanged = false
        let ch = UInt8((midiChannel - 1) & 0x0F)
        parser.feed(bytes) { m in
            if m.count == 3, m[0] == 0xB0 | ch, m[1] == 0 { sceneBank = Int(m[2]); return }
            if m.count == 2, m[0] == 0xC0 | ch {
                let scene = sceneBank * 128 + Int(m[1]) + 1
                currentScene = scene
                sceneChanged = true
                activity?.record(.rx, .mixer, .scene, "Scene \(scene) recall", bytes: m)
                return
            }
            guard let (p, v) = reader.read(m) else { return }
            lastHeard = now(); askedSince = nil
            received[p] = v
            let wasKnown = values[p] != nil
            let wasDifferent = values[p] != v
            if held[p] != nil {
                if let a = activity {
                    let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
                    a.record(.rx, .mixer, .poll, "\(d.text) (held)", bytes: NRPN.set(p, v, channel: midiChannel), advanced: true)
                }
                return
            }
            if wasDifferent {
                values[p] = v; changed = true
                if let a = activity {
                    let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
                    let raw = NRPN.set(p, v, channel: midiChannel)
                    if wasKnown { a.record(.rx, .mixer, d.kind, d.text, bytes: raw, advanced: false) }
                    else { a.record(.rx, .mixer, .poll, "Read \(d.text)", bytes: raw, advanced: true) }
                }
            } else if let a = activity {
                let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
                a.record(.rx, .mixer, .poll, "\(d.text) (unchanged)", bytes: NRPN.set(p, v, channel: midiChannel), advanced: true)
            }
        }
        if sceneChanged { askVisible(); onScene(); onChange() }
        if changed { updateLaw(); paint(); onChange() }
    }

    func dmixHeartbeat() {
        lastHeard = now()
        askedSince = nil
    }

    func paramHeard(_ p: Param, _ v: Int, rawBytes: [UInt8] = []) {
        guard mixerOnline else { return }
        lastHeard = now(); askedSince = nil
        received[p] = v
        let wasKnown = values[p] != nil
        let wasDifferent = values[p] != v
        if held[p] != nil {
            if let a = activity {
                let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
                a.record(.rx, .mixer, .poll, "\(d.text) (held)", bytes: rawBytes, advanced: true)
            }
            return
        }
        if wasDifferent {
            values[p] = v
            if let a = activity {
                let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
                if wasKnown { a.record(.rx, .mixer, d.kind, d.text, bytes: rawBytes, advanced: false) }
                else { a.record(.rx, .mixer, .poll, "Read \(d.text)", bytes: rawBytes, advanced: true) }
            }
            paint(); onChange()
        } else if let a = activity {
            let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
            a.record(.rx, .mixer, .poll, "\(d.text) (unchanged)", bytes: rawBytes, advanced: true)
        }
    }

    /// The mixer has been asked for values and hasn't answered for this long.
    var silentFor: TimeInterval { askedSince.map { now() - $0 } ?? 0 }

    private func updateLaw() {
        guard model.hasFaderLaw else { return }
        let before = law
        if let lawChoice { law = lawChoice }
        else if !model.findsLaw { law = .audio }
        else {
            let levels = (0..<MCU.strips).compactMap { target($0).flatMap { received[$0.level] } }
            if let found = Levels.detect(levels) { law = found }
        }
        if law != before { activity?.record(.sys, .bridge, .status, "Fader law: \(law.rawValue) taper") }
    }

    private func askVisible() {
        guard mixerOnline else { return }
        if model == .dmix {
            let vp = visible, vc = visibleOpenableChannels
            if vp != lastWatchParams || vc != lastWatchChannels {
                lastWatchParams = vp; lastWatchChannels = vc
                onWatchChange?(vp, vc)
            }
            nextRefresh = now() + Self.refreshEvery
            return
        }
        toAsk = visible.filter { held[$0] == nil }
        nextRefresh = now() + Self.refreshEvery
        askSome()
    }

    private func askSome() {
        guard mixerOnline, model != .dmix, !toAsk.isEmpty else { return }
        for p in toAsk.prefix(Self.asksPerTick) {
            let msg = NRPN.get(p, channel: midiChannel)
            toMixer(msg, "get\(p.number)")
            if let a = activity {
                let d = ParamLookup.describe(p, value: nil, on: model, law: law, name: self.name)
                a.record(.tx, .mixer, .poll, "Poll \(d.text)", bytes: msg, advanced: true)
            }
        }
        toAsk.removeFirst(min(Self.asksPerTick, toAsk.count))
        if askedSince == nil { askedSince = now() }
    }

    private func set(_ p: Param, _ v: Int) {
        values[p] = v
        held[p] = now() + Self.holdFor
        let rawBytes: [UInt8]
        if model == .dmix {
            rawBytes = toDMix?(p, v) ?? []
        } else {
            let msg = NRPN.set(p, v, channel: midiChannel)
            toMixer(msg, "set\(p.number)")
            rawBytes = msg
        }
        if let a = activity {
            let d = ParamLookup.describe(p, value: v, on: model, law: law, name: self.name)
            a.record(.tx, .mixer, d.kind, d.text, bytes: rawBytes, advanced: false)
        }
    }

    // MARK: - Timer (about 20 times a second)

    func tick() {
        let t = now()
        var repaint = false
        if mixerOnline {
            // A finger resting on a fader keeps its level ours.
            for i in 0..<MCU.strips where touched[i] && !mustLift[i] {
                if let p = target(i)?.level, held[p] != nil { held[p] = t + Self.holdFor }
            }
            if masterTouched && !masterMustLift, let p = masterTarget?.level, held[p] != nil {
                held[p] = t + Self.holdFor
            }
            let done = held.filter { $0.value <= t }.map(\.key)
            for p in done { held[p] = nil }
            if !done.isEmpty { toAsk = done.sorted() + toAsk.filter { !done.contains($0) } }
            if t >= nextRefresh, toAsk.isEmpty { askVisible() } else { askSome() }
        }
        for (i, last) in loose where t - last >= Self.looseRest { handle(.touch(i, false)) }
        if let last = masterLoose, t - last >= Self.looseRest { handle(.masterTouch(false)) }
        for (i, when) in snapBack where when <= t {
            snapBack[i] = nil
            if !touched[i] { painter.moved(i, to: nil); repaint = true }
        }
        if let when = masterSnapBack, when <= t {
            masterSnapBack = nil
            if !masterTouched { painter.movedMaster(to: nil); repaint = true }
        }
        for (i, when) in knobDown where t - when >= Self.holdTime {
            knobDown[i] = nil; repaint = true
            if opened != nil { flip(.eq) }
        }
        if let d = downAt.first(where: { t - $0.value >= Self.holdTime })?.key {
            downAt = downAt.filter { $0.key.button != d.button }   // two held together do it once
            run(layout.job(Gesture(d.button, held: true), on: model), d.strip)
        }
        if opened != nil || bus != nil && model.selects, blinkOn != blinked { blinked = blinkOn; repaint = true }
        for (i, until) in justTurned where until <= t { justTurned[i] = nil; repaint = true }
        for (i, n) in notes where n.until <= t { notes[i] = nil; repaint = true }
        if let f = flash, f.until <= t { flash = nil; repaint = true }
        if let a = asking, a.until <= t { asking = nil; repaint = true }
        if repaint { paint() }
        if surfaceOnline { sendMeters() }
    }

    // MARK: - Meters

    func metersHeard(_ m: MixerMeters) {
        guard surfaceOnline else { return }
        for i in 0..<MCU.strips {
            if let c = target(i)?.channel, let db = m.db(c, auxes: mixerAuxes) { peak[i] = max(peak[i], MCU.meterStep(db: db)) }
        }
    }

    private func sendMeters() {
        for i in 0..<MCU.strips {
            let p = peak[i]
            peak[i] = 0
            if p > 0 || metered[i] > 0 { toSurface(MCU.meter(i, p), "v\(i)") }
            metered[i] = p
            if p == MCU.clip { clipped[i] = now() + 1.5 }
            else if let off = clipped[i], off <= now() { clipped[i] = nil; toSurface(MCU.meter(i, MCU.clipOff), "c\(i)") }
        }
    }

    // MARK: - Extender

    func surfaceConnected() {
        surfaceOnline = true
        surfaceParser.reset()
        painter.model = surfaceModel
        painter.forget()
        touched = Array(repeating: false, count: MCU.strips)
        mustLift = touched; loose = [:]; snapBack = [:]
        masterTouched = false; masterMustLift = false; masterLoose = nil; masterSnapBack = nil; masterSeat = nil
        masterMotorUntil = now() + 2
        seat = Array(repeating: nil, count: MCU.strips)
        motorUntil = Array(repeating: now() + 2, count: MCU.strips)     // it may still be finding its feet
        tellTouch()
        paint(); onChange()
    }

    /// Whether the surface should send the moves of a fader it feels no finger on. Turned
    /// on, it answers with where each fader is, and that isn't a move.
    private func tellTouch() {
        guard surfaceOnline else { return }
        guard surfaceModel == .xTouchExtender || !needsTouch else { return }
        let msg = MCU.touchless(!needsTouch, model: surfaceModel)
        toSurface(msg, "touchless")
        activity?.record(.tx, .extender, .control, ParamLookup.describeSurfaceOut(key: "touchless", bytes: msg), bytes: msg, advanced: true)
        for i in 0..<MCU.strips { motorUntil[i] = max(motorUntil[i], now() + Self.motorTime) }
        if surfaceModel.hasMasterFader { masterMotorUntil = max(masterMotorUntil, now() + Self.motorTime) }
    }

    func surfaceDisconnected() {
        surfaceOnline = false
        releaseSoftKeys()
        opened = nil; knobDown = [:]; downAt = [:]; asking = nil; recDown = []
        touched = Array(repeating: false, count: MCU.strips)
        mustLift = touched; loose = [:]
        masterTouched = false; masterMustLift = false; masterLoose = nil; masterSnapBack = nil
        onChange()
    }

    func surfaceSent(_ bytes: [UInt8]) {
        surfaceParser.feed(bytes) { m in
            if let e = MCU.decode(m, model: surfaceModel) {
                if let a = activity {
                    let strip: Int? = {
                        switch e {
                        case .touch(let i, _), .fader(let i, _), .knob(let i, _), .knobPress(let i, _),
                             .rec(let i, _), .solo(let i, _), .mute(let i, _), .select(let i, _): return i
                        case .masterTouch, .masterFader, .bank, .channelStep: return nil
                        }
                    }()
                    let who = strip.flatMap { target($0) }.map { name($0.channel) }
                    let isTouched = strip.map { touched[$0] } ?? masterTouched
                    let d = ParamLookup.describeSurface(e, stripName: who, touched: isTouched)
                    if !mixerOnline {
                        if case .fader(let i, _) = e {
                            let t = now()
                            if t - (offlineFaderLogged[i] ?? -1) >= 0.15 {
                                offlineFaderLogged[i] = t
                                a.record(.rx, .extender, d.kind, d.text, bytes: m, advanced: false)
                            } else {
                                a.record(.rx, .extender, d.kind, d.text, bytes: m, advanced: true)
                            }
                        } else {
                            a.record(.rx, .extender, d.kind, d.text, bytes: m, advanced: false)
                        }
                    } else {
                        a.record(.rx, .extender, d.kind, d.text, bytes: m, advanced: true)
                    }
                }
                handle(e)
            } else {
                activity?.record(.rx, .extender, .raw, "Unused MIDI", bytes: m, advanced: true)
            }
        }
    }

    func handle(_ e: SurfaceEvent) {
        switch e {
        case .touch(let i, let down):
            loose[i] = nil
            touched[i] = down
            mustLift[i] = false
            // The motor settles on the real level. Told again in half a second,
            // because a fader the Extender sends back by itself could be touched
            // there, and the mixer would jump.
            if !down { paint(); snapBack[i] = now() + 0.5 }
        case .fader(let i, let position):
            moved(i, position)
        case .masterTouch(let down):
            masterLoose = nil
            masterTouched = down
            masterMustLift = false
            if !down { paint(); masterSnapBack = now() + 0.5 }
        case .masterFader(let position):
            movedMaster(position)
        case .bank(let dir):
            guard !layers.isEmpty else { return }
            let next = min(max(layer + dir, 0), layers.count - 1)
            if next != layer { show(layer: next) }
        case .channelStep(let dir):
            if opened != nil {
                turnPage(dir)
            } else if !layers.isEmpty {
                let next = min(max(layer + dir, 0), layers.count - 1)
                if next != layer { show(layer: next) }
            }
        case .mute(let i, let down):
            guard down, mixerOnline else { return }
            guard spilled == nil else { say("MUTE does nothing while sends are spilled"); return paint() }
            guard let p = target(i)?.mute, let v = values[p] else { return }
            set(p, v == 0 ? 1 : 0)
            paint()
        case .knob(let i, let clicks):
            knobDown[i] = nil; downAt[Down(button: .knob, strip: i)] = nil       // a turn isn't a press
            if opened != nil { return openedTurn(i, clicks) }
            guard mixerOnline, let p = target(i)?.pan, let v = values[p] else { return }
            turnPan(i, p, Pan.turned(v, by: clicks, centre: model.panCentre))
        case .knobPress(let i, let down):
            if opened != nil {                          // the open channel's own page says what a press does
                if mixerOnline { openedPress(i, down) }
            } else {
                pressed(.knob, i, down)
            }
        case .rec(let i, let down):
            if !asksToSteal(i, down) { pressed(.rec, i, down) }
        case .select(let i, let down):
            if !(down && answered(i)) { pressed(.select, i, down) }
        case .solo(let i, let down):
            if down, !(model.softKeys > 0 && layout.soloPressesSoftKeys) {
                solo(i)
            } else if down {
                guard mixerOnline, i < model.softKeys else { return }
                softKeyDown[i] = true
                let msg = NRPN.softKey(i + 1, down: true, channel: midiChannel)
                toMixer(msg, nil)
                activity?.record(.tx, .mixer, .button, "SoftKey \(i + 1) press", bytes: msg)
            } else if softKeyDown[i] {
                softKeyDown[i] = false
                let msg = NRPN.softKey(i + 1, down: false, channel: midiChannel)
                toMixer(msg, nil)
                activity?.record(.tx, .mixer, .button, "SoftKey \(i + 1) release", bytes: msg)
            }
            paint()
        }
    }

    // MARK: - Jobs

    /// A press does its job at once, unless holding the button does something too:
    /// then it waits to be let go, and holding it (in `tick`) does the other job.
    private func pressed(_ b: StripButton, _ i: Int, _ down: Bool) {
        let d = Down(button: b, strip: i)
        if layout.job(Gesture(b, held: true), on: model) == .nothing {
            if down { run(layout.job(Gesture(b, held: false), on: model), i) }
        } else if down {
            downAt[d] = now()
        } else if downAt.removeValue(forKey: d) != nil {
            run(layout.job(Gesture(b, held: false), on: model), i)
        }
    }

    private func run(_ j: StripJob, _ i: Int) {
        switch j {
        case .nothing: return
        case .select: if model.selects { select(i) }
        case .sends: toggleSends(i)
        case .spill: spill(i)
        case .centrePan:
            guard mixerOnline, let p = target(i)?.pan, values[p] != nil else { return }
            turnPan(i, p, model.panCentre)
        case .open: if mixerOnline { open(i) }
        case .layer: if let n = layerFor(rec: i) { show(layer: n) }
        }
    }

    /// The strip's channel, or back to the main mix if one is spilled.
    private func spill(_ i: Int) {
        if spilled != nil { return show(bus: nil) }
        guard let c = channel(layer: layer, strip: i).map(whole) else { return }
        show(spill: c)
    }

    func show(spill c: Channel) {
        let buses = (0..<MCU.strips).compactMap { layout.bus($0, on: model) }
        guard !buses.isEmpty else { say("No buses are set under Sends bus"); return paint() }
        guard buses.contains(where: { model.level(c, to: $0) != nil }) else { say("\(name(c)) has no sends"); return paint() }
        bus = nil; spilled = c
        say("\(name(c)) sends\non faders")
        activity?.record(.sys, .bridge, .status, "Spill \(name(c))'s sends")
        if model.selects, mixerOnline { selectOnMixer(c) }     // as its Sel key would, so the mixer shows it too
        jobsChanged()
    }

    // MARK: - Selecting

    private func select(_ i: Int) {
        guard mixerOnline, let c = target(i)?.channel else { return }
        switch selectOnMixer(c, tell: opened == nil) {
        case .sent: break
        case .cant: say("Can't select \(name(c)) on the \(model.name)"); return paint()
        case .notOnLayer: if opened == nil { say(notOnLayer(c)); return paint() }    // the knobs still follow it
        }
        // With a channel open, the knobs move to this one, on the same page if it has it.
        if opened != nil, opened != c, settings[c.id] != nil, !MixerControl.list(for: c, on: model).isEmpty {
            let title = pageInfo?.title
            open(c)
            page = pages.firstIndex { $0.title == title } ?? 0
            paint()
        }
    }

    /// Selects `c` on the mixer, from the strip it's on in the layer the SQ is
    /// showing. Its answer says whether that was the right one (`selectionHeard`).
    @discardableResult
    private func selectOnMixer(_ c: Channel, tell: Bool = false, again: Bool = false, before: Channel?? = nil) -> MixerSelect {
        if model == .dmix {
            guard toSelect(c, 0) else { return .cant }
            selected = c
            paint()
            return .sent
        }
        let strip: Int
        if mixerLayers.isEmpty {                        // its layers unread: an SQ-5's standard ones, on layers A to C
            guard let p = model.place(c) else { return .cant }
            strip = p % 16
        } else if let s = sqLayers.strip(of: whole(c).id, in: wholeLayers), !sqIsRack || sqLayers.known != nil {
            strip = s
        } else if sqIsRack, let at = sqLayers.place(of: whole(c).id, in: wholeLayers) {     // a rack: show its layer first
            guard toShowLayer(at.layer) else { return .cant }
            sqLayers.layerKey(at.layer)
            strip = at.strip
        } else {
            return .notOnLayer
        }
        guard toSelect(c, strip) else { return .cant }
        selectAsked = SelectAsked(channel: c, strip: strip, before: before ?? selected, at: now(), again: again, tell: tell)
        return .sent
    }

    /// The SQ's layers with each stereo pair as its left half, as `whole` has it.
    private var wholeLayers: [[String]] { mixerLayers.map { $0.map { id in model.channel(id).map { whole($0).id } ?? id } } }

    private func notOnLayer(_ c: Channel) -> String {
        if sqLayers.isUnknown || sqIsRack { return "\(name(c)) isn't on any SQ layer" }
        return "\(name(c)) isn't on the SQ's layer \(sqLayers.known.map(Self.letter) ?? "in use")"
    }

    /// We, another app or the mixer's own Sel keys. The answer to our own select
    /// says which layer the SQ is showing; if it picked another channel, this one
    /// is tried again from its strip there, or what was selected is put back.
    func selectionHeard(_ heard: Channel?) {
        let c = heard.map(whole)
        if let a = selectAsked, now() - a.at < 1 {
            selectAsked = nil
            if let c { sqLayers.heard(c.id, strip: a.strip, in: wholeLayers) }
            if c != whole(a.channel), !a.again, !mixerLayers.isEmpty, mixerOnline {
                let r = selectOnMixer(a.channel, tell: a.tell, again: true, before: a.before)
                if r == .notOnLayer, a.tell { say(notOnLayer(a.channel)); paint() }
                if r != .sent, let b = a.before, b != c { selectOnMixer(b, again: true, before: b) }    // put back what was selected
            }
        }
        guard c != selected else { return }
        selected = c; paint()
    }

    /// One of the SQ's own Sel keys, which says the strip as well as the channel.
    func selKeyHeard(strip: Int, _ c: Channel?) {
        guard let c else { return }
        sqLayers.heard(whole(c).id, strip: strip, in: wholeLayers)
    }

    private func toggleSends(_ i: Int) {
        guard let b = layout.bus(i, on: model) else {
            say("Strip \(i + 1) has no sends bus"); paint()
            return
        }
        show(bus: bus == b ? nil : b)
    }

    /// On an SQ a steady SELECT is the selected channel, so the one whose sends
    /// are on the faders blinks. With a channel open its own blinks instead, on
    /// any mixer: nothing else on the Extender says which one it is.
    private var blinkOn: Bool { Int((now() - blinkSince) * 2) % 2 == 0 }

    // MARK: - One channel's settings

    private func open(_ i: Int) {
        guard let c = target(i)?.channel else { return }
        let allowed: String = {
            switch model {
            case .sq: return "inputs, auxes"
            case .cq: return "inputs 1-16, outputs"
            case .dmix: return "inputs, auxes, subgroups, matrices"
            }
        }()
        guard !MixerControl.list(for: c, on: model).isEmpty else { return say("Only \(allowed) and LR open") }
        guard settings[c.id] != nil else { return say("No answer from the \(model.name) for \(name(c))") }
        open(c)
        selectOnMixer(c)                                // if it can't, it's open here all the same
    }

    private func open(_ c: Channel) {
        opened = c; page = 0; notes = [:]; bandPart = [:]; justTurned = [:]; knobDown = [:]
        say("\(name(c))\nopen. Knob 1: turn = pages, press = back")
        activity?.record(.sys, .bridge, .status, "Open \(name(c)) settings")
    }

    private func openedPress(_ i: Int, _ down: Bool) {
        switch job(i) {
        case .empty, .detail: break
        case .back:
            if down { opened = nil; flash = nil; paint() }
        case .dynamics(_, let on, _), .onOff(_, let on):
            if down { flip(on) }
        case .band(_, let parts):                   // short: the next of its settings; long (in tick): the whole EQ
            if down { knobDown[i] = now() }
            else if knobDown.removeValue(forKey: i) != nil {
                bandPart[i] = (bandPart[i, default: 0] + 1) % parts.count
                flash = nil; justTurned[i] = now() + 1.5; paint()
            }
        }
    }

    private func openedTurn(_ i: Int, _ clicks: Int) {
        if case .back = job(i) { return turnPage(clicks) }
        guard let s = turns(i), let c = opened else { return }
        guard let set = settings[c.id], let old = set[s] else { return }
        guard s.works(with: set) else { say("Only a bell has a width\({ if case .band = job(i) { return ": press for shape" }; return "" }())"); return paint() }
        let new = s.turned(old, by: clicks)
        justTurned[i] = now() + 1.5
        flash = nil
        if new != old { change(s, to: new) } else { paint() }
    }

    /// Other things on the pages: a channel that's open stays open, to see them.
    private func pagesChanged() {
        page = min(page, max(pages.count - 1, 0))
        bandPart = [:]; justTurned = [:]; knobDown = [:]
        paint(); onChange()
    }

    /// One page per flick, however many clicks it was.
    private func turnPage(_ clicks: Int) {
        let pages = pages, t = now(), new = min(max(page + clicks.signum(), 0), pages.count - 1)
        guard new != page, t - pageTurned > 0.3 else { return }
        page = new; pageTurned = t; justTurned = [:]; knobDown = [:]
        say("Page \(new + 1) of \(pages.count):\n\(pages[new].title)")
        paint()
    }

    /// What this knob turns right now.
    private func turns(_ i: Int) -> MixerControl? {
        switch job(i) {
        case .empty, .back, .onOff: return nil
        case .dynamics(_, _, let value), .detail(_, _, let value): return value
        case .band(_, let parts): return parts[bandPart[i, default: 0] % parts.count]
        }
    }

    private func flip(_ s: MixerControl) {
        guard let c = opened else { return }
        flash = nil
        // Only from a state the mixer has told us.
        if let on = settings[c.id]?[s] { change(s, to: 1 - on) } else { couldNot(s, c) }
    }

    private func change(_ s: MixerControl, to v: Int) {
        guard let c = opened else { return }
        guard !s.locked(on: c) else { say("Aux comp locked: may limit in-ears"); return paint() }
        if toSet(s, c, v) { settingHeard(s, c, v) } else { couldNot(s, c) }
    }
    private func couldNot(_ s: MixerControl, _ c: Channel) { say("Can't set \(s.name) for \(name(c))"); paint() }

    /// We or another app changed something.
    func settingHeard(_ s: MixerControl, _ c: Channel, _ v: Int) {
        if model == .dmix {
            settings[c.id, default: [:]][s] = v
            settingHeld["\(c.id) \(s.rawValue)"] = now() + 1.5
            if opened == c { paint() }
            return
        }
        guard settings[c.id] != nil else { return }
        settings[c.id]?[s] = v
        settingHeld["\(c.id) \(s.rawValue)"] = now() + 1.5
        if opened == c { paint() }
    }

    /// The mixer's own account, about once a second; empty when it's gone.
    func settingsRead(_ new: [String: [MixerControl: Int]]) {
        let t = now()
        settingHeld = settingHeld.filter { $0.value > t }
        var merged = new
        for (id, old) in settings where merged[id] != nil {
            for (s, v) in old where settingHeld["\(id) \(s.rawValue)"] != nil { merged[id]?[s] = v }
        }
        if merged != settings { settings = merged; if opened != nil { paint() } }
    }

    /// The knob's ring and the display under the name, while a channel is open.
    private func openedView(_ i: Int, _ c: Channel) -> (ring: Int?, text: String) {
        let set = settings[c.id] ?? [:]
        func line(_ labels: [String], _ value: String) -> String {
            let l = labels.first { $0.count + value.count <= 6 } ?? labels.first { $0.count + value.count <= 7 } ?? ""
            return l + String(repeating: " ", count: max(0, 7 - l.count - value.count)) + value
        }
        let labels: [String], on: MixerControl, always: Bool
        switch job(i) {
        case .empty: return (nil, "")
        case .onOff(let l, let s):
            guard let v = set[s] else { return (nil, line(l, "?")) }
            return (v == 1 ? 11 : nil, line(l, s.text(v)))
        case .back:                                     // the ring shows the page too; whose it is, SELECT's flashing says
            let n = pages.count, text = "\(page + 1)/\(n)"
            return (1 + page * 10 / max(n - 1, 1), text.count < 5 ? "Pg " + text : "Pg" + text)
        case .dynamics(let l, let s, _): labels = l; on = s; always = false
        case .detail(let l, let s, _): labels = l; on = s; always = true
        case .band(let l, _): labels = [l]; on = .eq; always = false
        }
        guard let s = turns(i), let v = set[s], let lit = set[on].map({ $0 == 1 }) else { return (nil, line(labels, "?")) }
        guard s.works(with: set) else { return (nil, line(labels, "--")) }
        var text = s.text(v)
        if on == .eq, s.kind == .frequency, !text.hasSuffix("k") { text += "Hz" }
        return (lit ? 1 + Int((s.fraction(v) * 10).rounded()) : nil, line(labels, lit || always || justTurned[i] != nil ? text : "--"))
    }

    private func solo(_ i: Int) {
        guard mixerOnline, let c = target(i)?.channel else { return }
        let on = !solos.contains(c.id)
        if toSolo(c, on) {
            if model == .cq { soloHeld[c.id] = now() + 0.25 }
            soloHeard(c, on)
        } else { say("No solo for \(name(c))"); paint() }
    }

    func soloHeard(_ heard: Channel, _ on: Bool) {
        let c = whole(heard)
        if on { solos.insert(c.id) } else { solos.remove(c.id) }
        paint()
    }

    /// CQ: the live set of soloed channels, from UDP packet 0A.
    func solosHeard(_ live: Set<String>) {
        let t = now()
        soloHeld = soloHeld.filter { $0.value > t }
        var next = live
        for id in soloHeld.keys {
            if solos.contains(id) { next.insert(id) } else { next.remove(id) }
        }
        if next != solos { solos = next; paint() }
    }

    func clearSolos() {
        soloHeld = [:]
        if !solos.isEmpty { solos = []; paint() }
    }

    private func moved(_ i: Int, _ position: Int) {
        let t = now()
        seat[i] = position
        if loose[i] != nil { loose[i] = t }
        else if !touched[i] {
            let want = target(i).flatMap { values[$0.level] }.map { levelPosition($0) }, off = want.map { abs($0 - position) } ?? 0
            if needsTouch || !mixerOnline || t < motorUntil[i] || off <= Self.looseStart {
                // Nudged without a finger on it, or the motor reporting its own
                // move. Put it back if it ends up somewhere else.
                if needsTouch && mixerOnline && off > Self.looseStart, t - (noTouchLogged[i] ?? -1) >= 0.25 {
                    noTouchLogged[i] = t
                    let who = target(i).map { name($0.channel) } ?? "Strip \(i + 1)"
                    activity?.record(.rx, .extender, .fader, "Strip \(i + 1) (\(who)) fader moved without touch (ignored)", bytes: MCU.fader(i, position))
                }
                snapBack[i] = off > 200 ? t + 0.5 : nil
                if t < motorUntil[i] { motorUntil[i] = max(motorUntil[i], t + Self.fightRest) }     // still fighting the motor
                if want == nil { painter.moved(i, to: nil) }        // it's told its place once that's known
                return
            }
            loose[i] = t; touched[i] = true; mustLift[i] = false
        }
        painter.moved(i, to: position)
        guard mixerOnline, !mustLift[i], let p = target(i)?.level, let old = values[p] else {
            if !touched[i] { snapBack[i] = now() + 0.5 }
            return
        }
        let v = levelRaw(position: position)
        guard v != old else { return }
        set(p, v)
        paint()
    }

    private func turnPan(_ i: Int, _ p: Param, _ v: Int) {
        set(p, v)
        notes[i] = (Pan.text(v, centre: model.panCentre), now() + 1.5)
        paint()
    }

    private func releaseSoftKeys() {
        for i in 0..<MCU.strips where softKeyDown[i] {
            softKeyDown[i] = false
            if mixerOnline {
                let msg = NRPN.softKey(i + 1, down: false, channel: midiChannel)
                toMixer(msg, nil)
                activity?.record(.tx, .mixer, .button, "SoftKey \(i + 1) release", bytes: msg)
            }
        }
    }

    // MARK: - Layers and buses

    func show(layer n: Int) {
        guard layers.indices.contains(n) else { return }
        layer = n; spilled = nil
        say("Layer \(layerHead(n))\n\(layers[n].name)")
        activity?.record(.sys, .bridge, .status, "Layer \(layerTitle(n))")
        jobsChanged()
    }

    func show(bus b: Bus?) {
        bus = b; spilled = nil
        say(b.map { "Sends on faders: \(name($0.master))" } ?? "Main mix")
        activity?.record(.sys, .bridge, .status, b.map { "Sends on faders: \(name($0.master))" } ?? "Main mix")
        jobsChanged()
    }

    private func layoutChanged() {
        if let b = bus, !layout.buses.contains(b.id) { bus = nil }
        dealLayers()
        jobsChanged()
    }

    /// The strips now control other things. Old values are dropped rather than
    /// trusted, so the faders wait for fresh ones (a tenth of a second or so).
    private func jobsChanged() {
        liftTouched()
        opened = nil; knobDown = [:]; downAt = [:]; asking = nil
        notes = [:]; snapBack = [:]
        let keep = held
        values = values.filter { keep[$0.key] != nil }
        received = [:]
        askVisible()
        paint(); onChange()
    }

    private func movedMaster(_ position: Int) {
        let t = now()
        masterSeat = position
        if masterLoose != nil { masterLoose = t }
        else if !masterTouched {
            let want = masterTarget.flatMap { values[$0.level] }.map { levelPosition($0) }
            let off = want.map { abs($0 - position) } ?? 0
            if needsTouch || !mixerOnline || t < masterMotorUntil || off <= Self.looseStart {
                masterSnapBack = off > 200 ? t + 0.5 : nil
                if t < masterMotorUntil { masterMotorUntil = max(masterMotorUntil, t + Self.fightRest) }
                if want == nil { painter.movedMaster(to: nil) }
                return
            }
            masterLoose = t; masterTouched = true; masterMustLift = false
        }
        painter.movedMaster(to: position)
        guard mixerOnline, !masterMustLift, let p = masterTarget?.level, let old = values[p] else {
            if !masterTouched { masterSnapBack = now() + 0.5 }
            return
        }
        let v = levelRaw(position: position)
        guard v != old else { return }
        set(p, v)
        paint()
    }

    private func liftTouched() {
        for i in 0..<MCU.strips where touched[i] { mustLift[i] = true }
        if masterTouched { masterMustLift = true }
    }

    /// Longer ones stay longer, up to about 3 seconds for all 8 displays.
    private func say(_ text: String) { flash = (text, now() + max(1.2, 0.35 * Double(Self.cells(text).count))) }

    /// A message along the 8 displays' lower lines, 7 letters each. A word is never
    /// split between two displays unless it's longer than one, and "\n" starts the next.
    static func cells(_ text: String, width: Int = 7) -> [String] {
        var out: [String] = []
        for chunk in text.split(separator: "\n") {
            var line = ""
            for word in chunk.split(separator: " ") {
                var w = String(word)
                if line.isEmpty, w.count <= width { line = w; continue }
                if !line.isEmpty, line.count + 1 + w.count <= width { line += " " + w; continue }
                if !line.isEmpty { out.append(line); line = "" }
                while w.count > width {                     // at a hyphen, or in halves rather than leaving two letters over
                    if let d = w.prefix(width).lastIndex(of: "-"), d > w.startIndex {
                        let cut = w.distance(from: w.startIndex, to: d) + 1
                        out.append(String(w.prefix(cut))); w = String(w.dropFirst(cut))
                    } else {
                        let cut = w.count <= 2 * width - 2 ? (w.count + 1) / 2 : width - 1
                        out.append(w.prefix(cut) + "-"); w = String(w.dropFirst(cut))
                    }
                }
                line = w
            }
            if !line.isEmpty { out.append(line) }
        }
        return out
    }
    /// What each display shows: whole words if they fit, else as many letters as fit.
    static func message(_ text: String) -> [String] {
        let fits = [cells(text), cells(text.replacingOccurrences(of: "\n", with: " "))].first { $0.count <= MCU.strips }
        if let fits { return (0..<MCU.strips).map { $0 < fits.count ? fits[$0].padding(toLength: 7, withPad: " ", startingAt: 0) : String(repeating: " ", count: 7) } }
        let c = Array(String(text.replacingOccurrences(of: "\n", with: " ").prefix(56)).padding(toLength: 56, withPad: " ", startingAt: 0))
        return (0..<MCU.strips).map { String(c[($0 * 7)..<($0 * 7 + 7)]) }
    }

    // MARK: - Painting

    func views() -> [StripView] {
        let message: [String]? = {
            let text = mixerPaused ? "\(model.name) link paused" : !mixerOnline ? "Waiting for the \(model.name)" : flash?.text
            return text.map(Self.message)
        }()
        let question = asking.map { (top: Self.message("Steal SQ layers?"), bottom: Self.message($0.steal.short)) }
        return (0..<MCU.strips).map { i in
            var v = StripView()
            v.rec = recLit(i)
            let sends = opened == nil && bus != nil && layout.bus(i, on: model) == bus
            if let opened, target(i)?.channel == opened { v.select = blinkOn }
            else { v.select = sends ? !model.selects || blinkOn : selected != nil && target(i)?.channel == selected }
            v.solo = softKeyDown[i] || target(i).map { solos.contains($0.channel.id) } ?? false
            if let t = target(i) {
                v.top = name(t.channel)
                v.colour = colour(t.channel)
                if mixerOnline {
                    v.mute = (values[t.mute] ?? 0) != 0
                    if let p = t.pan, let pan = values[p] { v.ring = 1 + Int((Double(pan) / Double(Pan.full) * 10).rounded()) }
                    if let raw = values[t.level] {
                        let db = Levels.text(db: levelDB(raw))
                        v.fader = levelPosition(raw)
                        v.bottom = db.count <= 5 && db != "-inf" ? db + "dB" : db
                    } else { v.bottom = "..." }
                    if let n = notes[i] { v.bottom = n.text }
                }
            } else {
                v.fader = mixerOnline ? 0 : nil
                // Keep the backlight on while a message runs across the strips.
                v.colour = message == nil ? 0 : 7
            }
            if mixerOnline, let c = opened {
                let o = openedView(i, c)
                v.ring = o.ring
                if !touched[i] {                        // a touched fader still shows its level
                    v.bottom = o.text
                    if let band = turns(i)?.bandColour { v.colour = band }
                    else if target(i) == nil, !o.text.isEmpty { v.colour = 7 }      // an empty strip's display is off
                }
            }
            if let message { v.bottom = message[i] }
            if let question, mixerOnline {
                let answer = i == Self.yes ? "YES" : i == Self.no ? "NO" : nil
                v.top = answer ?? question.top[i]; v.bottom = answer == nil ? question.bottom[i] : "SELECT"
                v.colour = i == Self.yes ? 2 : i == Self.no ? 1 : 7
                v.select = answer != nil
            }
            return v
        }
    }

    func paint() {
        guard surfaceOnline else { return }
        let v = views()
        let masterPos = mixerOnline ? masterTarget.flatMap { values[$0.level] }.map(levelPosition) : nil
        let assign: String? = surfaceModel.hasMasterFader
            ? String((followsMixer ? layerHead(layer) : "L\(layer + 1)").prefix(2))
            : nil
        for (key, bytes) in painter.paint(v, touched: touched, masterFader: masterPos, masterTouched: masterTouched, assignment: assign) {
            toSurface(bytes, key)
            activity?.record(.tx, .extender, .raw, ParamLookup.describeSurfaceOut(key: key, bytes: bytes), bytes: bytes, advanced: true)
            if key == "fm", let mf = masterPos {
                if masterSeat.map({ abs($0 - mf) > 200 }) ?? true { masterMotorUntil = max(masterMotorUntil, now() + Self.motorTime) }
                masterSeat = mf
                continue
            }
            guard key.first == "f", let i = Int(key.dropFirst()), v.indices.contains(i), let f = v[i].fader else { continue }
            if seat[i].map({ abs($0 - f) > 200 }) ?? true { motorUntil[i] = max(motorUntil[i], now() + Self.motorTime) }
            seat[i] = f
        }
        onPaint(v)
    }

    /// Menu "Resend Everything to the Extender".
    func repaintAll() { painter.forget(); tellTouch(); paint() }

    /// Dark strips and buttons and faders that need a touch again, for when the app quits. Motors stay put.
    static func blank(model: SurfaceModel = .xTouchExtender) -> [[UInt8]] {
        var p = SurfacePainter()
        p.model = model
        var msgs = p.paint(Array(repeating: StripView(), count: MCU.strips),
                           touched: Array(repeating: false, count: MCU.strips)).map(\.bytes)
        if model == .xTouchExtender { msgs.append(MCU.touchless(false, model: model)) }
        return msgs
    }
}
