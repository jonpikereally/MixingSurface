import Foundation

/// Joins the parts: settings, the network link, the Extender's MIDI port and
/// the controller. Everything here runs on the main thread.
final class Bridge {
    let controller = Controller()
    let link = MixerLink()
    let dmix = DMixLink()
    let surface = SurfaceMIDI(), network = NetworkExtender()
    let activity = ActivityLog()
    lazy var personalMix = PersonalMix(self)
    var onChange: () -> Void = {}
    var onSurfacePaint: ([StripView]) -> Void = { _ in }
    var onMeterStep: (Int, Int) -> Void = { _, _ in }
    var virtualSurfaceOpen = false { didSet { if virtualSurfaceOpen != oldValue { surfaceChanged() } } }
    private var hasExtender: Bool { extenderOnNetwork ? network.isConnected : surface.isConnected }
    private var hasSurface: Bool { hasExtender || virtualSurfaceOpen }
    private(set) var problems: [ErrorCode: AppError] = [:]

    let settings: SettingsStore
    private var ticker: Timer?
    private var surfaceMissingSince: TimeInterval?
    private var silentRestarts = 0
    private var dmixLastPing: TimeInterval = 0
    private var dmixMeters: DMixMetersLink?
    private var names: NativeReader?
    private var namesAgain: DispatchWorkItem?
    private var namesFailed = 0
    private var keeping = false
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(_ settings: SettingsStore = UserDefaults.standard) {
        self.settings = settings
        controller.activity = activity
        controller.showLocked = showLocked
    }

    static let silentAfter: TimeInterval = 5
    static let missingAfter: TimeInterval = 4

    /// Which mixer the Extender controls. Each keeps its own address, fader
    /// law, layers and names.
    var mixer: MixerModel {
        get { settings.string(forKey: "mixer").flatMap(MixerModel.init(rawValue:)) ?? .sq }
        set {
            guard newValue != mixer else { return }
            link.stop()                     // first, so nothing reaches the wrong mixer
            dmix.stop()
            dmixMeters?.stop(); dmixMeters = nil
            settings.set(newValue.rawValue, forKey: "mixer")
            useMixer()
            connectMixer()
        }
    }
    /// SQ only: it's an SQ-Rack, so SELECT may move its layer. The same address,
    /// layers and names as the SQ: only how it selects changes.
    var sqRack: Bool {
        get { settings.object(forKey: "sqRack") as? Bool ?? false }
        set {
            settings.set(newValue, forKey: "sqRack")
            controller.sqIsRack = mixer == .sq && newValue
            onChange()
        }
    }
    /// Format, as the setup offers it.
    var format: MixerFormat {
        get {
            switch mixer {
            case .cq: return .cq
            case .dmix: return .dmix
            case .sq: return sqRack ? .sqRack : .sq
            }
        }
        set {
            if newValue.model == .sq, sqRack != (newValue == .sqRack) { sqRack = newValue == .sqRack }
            mixer = newValue.model
        }
    }
    private func key(_ k: String, _ m: MixerModel? = nil) -> String { (m ?? mixer) == .sq ? k : k + "-" + (m ?? mixer).rawValue }

    var mixerAddress: String {
        get { settings.string(forKey: key("mixerAddress")) ?? "" }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard v != mixerAddress else { return }
            settings.set(v, forKey: key("mixerAddress"))
            connectMixer()
        }
    }
    var midiChannel: Int {
        get { mixer.fixedMIDIChannel ?? chosenChannel }
        set {
            guard mixer.fixedMIDIChannel == nil, newValue != midiChannel else { return }
            settings.set(newValue, forKey: "midiChannel")
            controller.midiChannel = midiChannel
            link.restart(after: 0.1)
        }
    }
    private var chosenChannel: Int { let c = settings.integer(forKey: "midiChannel"); return (1...16).contains(c) ? c : 1 }
    /// Nil is automatic.
    var faderLaw: FaderLaw? {
        get { settings.string(forKey: key("faderLaw")).flatMap(FaderLaw.init(rawValue:)) }
        set { settings.set(newValue?.rawValue, forKey: key("faderLaw")); controller.lawChoice = newValue }
    }
    var surfaceModel: SurfaceModel {
        get { settings.string(forKey: "surfaceModel").flatMap(SurfaceModel.init(rawValue:)) ?? .xTouchExtender }
        set {
            guard newValue != surfaceModel else { return }
            settings.set(newValue.rawValue, forKey: "surfaceModel")
            surface.surfaceModel = newValue
            controller.surfaceModel = newValue
            if !newValue.supportsNetwork && extenderOnNetwork {
                extenderOnNetwork = false
            }
            onChange()
        }
    }
    var extenderPort: String? {
        get { settings.string(forKey: "extenderPort") }
        set { settings.set(newValue, forKey: "extenderPort"); surface.exactName = newValue }
    }
    /// Off: a fader moves its level even if the Extender doesn't feel a finger on it.
    var needsTouch: Bool {
        get { settings.object(forKey: "needsTouch") as? Bool ?? true }
        set { settings.set(newValue, forKey: "needsTouch"); controller.needsTouch = newValue; onChange() }
    }
    static let needsTouchTitle = "Require touch to move faders"
    static let needsTouchNote = "Turn this off if a fader springs back because the Extender doesn't sense your finger on it. Every fader then moves its level whenever it moves, so a bump does too."
    /// Locks disruptive setup and configuration changes during a show.
    /// Belongs to this computer, not to a saved configuration.
    var showLocked: Bool {
        get { settings.object(forKey: "showLocked") as? Bool ?? false }
        set {
            guard newValue != showLocked else { return }
            settings.set(newValue, forKey: "showLocked")
            controller.showLocked = newValue
            ErrorReporter.note(newValue ? "Show Lock turned on" : "Show Lock turned off")
            activity.record(.sys, .bridge, .status, newValue ? "Show Lock ON" : "Show Lock OFF")
            onChange()
        }
    }
    static let showLockTitle = "Show Lock"
    static let showLockNote = "Locks mixer, connection, layout and configuration changes during a show. Faders, mutes, sends, Reconnect, Resend and Live Monitor keep working."
    /// Session-only: disconnects from the mixer without quitting so another app
    /// can use its MIDI port. Never persisted across restarts so a power cut always reconnects.
    var mixerPaused = false {
        didSet {
            guard mixerPaused != oldValue else { return }
            controller.mixerPaused = mixerPaused
            if mixerPaused {
                for c in [ErrorCode.mixerUnreachable, .offNetwork, .mixerSilent, .mixerBusy, .badAddress, .noAddress, .localNetworkDenied] { clear(c) }
                stopNames()
                link.stop()
                dmix.stop()
                dmixMeters?.stop(); dmixMeters = nil
                ErrorReporter.note("\(mixer.name) link paused")
                activity.record(.sys, .bridge, .status, "\(mixer.name) link paused")
                onChange()
            } else {
                ErrorReporter.note("\(mixer.name) link resumed")
                activity.record(.sys, .bridge, .status, "\(mixer.name) link resumed")
                connectMixer()
            }
        }
    }
    static let pauseTitle = "Pause Mixer Link"
    static let resumeTitle = "Resume Mixer Link"
    static let pauseNote = "Disconnects from the mixer without stopping MixingSurface, so another app can use its MIDI connection. The mix stays as it is."
    /// The Extender is at `extenderAddress` on the network, instead of on a MIDI port.
    var extenderOnNetwork: Bool {
        get { settings.object(forKey: "extenderOnNetwork") as? Bool ?? false }
        set { guard newValue != extenderOnNetwork else { return }; settings.set(newValue, forKey: "extenderOnNetwork"); useExtender() }
    }
    var extenderAddress: String {
        get { settings.string(forKey: "extenderAddress") ?? "" }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard v != extenderAddress else { return }
            settings.set(v, forKey: "extenderAddress")
            if extenderOnNetwork { useExtender() }
        }
    }
    /// How the Extender is connected now, or nil.
    var extenderName: String? { extenderOnNetwork ? (network.isConnected ? "Network (\(extenderAddress))" : nil) : surface.portName }

    /// After choosing another place for it.
    private func useExtender() {
        for c in [ErrorCode.extenderNotFound, .extenderSendFailed, .extenderBadAddress, .extenderNoAnswer] { clear(c) }
        if controller.surfaceOnline { controller.surfaceDisconnected() }
        joinNetwork()
        surfaceChanged()
    }
    private func joinNetwork() {
        if !extenderOnNetwork { network.stop() }
        else if let p = NetworkExtender.Place(extenderAddress) { network.start(p) }
        else { network.stop(); report(AppError(.extenderBadAddress, extenderAddress.nonEmpty ?? "empty")) }
    }
    /// Names (and colours on an SQ), over the mixer's own undocumented protocol.
    /// On a CQ it decides about meters and opening channels too, because staying connected
    /// keeps CQ MixPad on a computer out.
    var readsNames: Bool {
        get { settings.object(forKey: key("readsNames")) as? Bool ?? true }
        set {
            settings.set(newValue, forKey: key("readsNames"))
            if mixer == .dmix {
                dmix.readsNames = newValue
                if !newValue { controller.mixerLabels = [:] }
                onChange()
                return
            }
            stopNames()
            controller.mixerLabels = [:]
            if controller.mixerOnline { readNames() }
            onChange()
        }
    }

    /// Levels on the Extender's meters. While it's plugged in this keeps one of
    /// the mixer's app connections open.
    var showsMeters: Bool {
        get { settings.object(forKey: key("showsMeters")) as? Bool ?? true }
        set { settings.set(newValue, forKey: key("showsMeters")); onChange() }        // the next tick acts on it
    }
    /// Meters, solo and opening a channel need the connection to stay open.
    private var listens: Bool { (mixer == .sq || readsNames) && controller.surfaceOnline }

    private func clearNameProblems() { for c in [ErrorCode.namesNotRead, .namesUnknownFormat, .mixerTaken] { clear(c) } }

    private func stopNames() {
        namesAgain?.cancel(); namesAgain = nil
        names?.cancel(); names = nil
        controller.settingsRead([:]); controller.selectionHeard(nil)
        if mixer == .cq { controller.clearSolos() }
        namesFailed = 0
        clearNameProblems()
    }

    /// Connects for a moment, reads the names and leaves; or stays, for meters.
    private func readNames(after delay: TimeInterval = 0) {
        namesAgain?.cancel(); namesAgain = nil
        keeping = listens
        guard mixer.usesMIDI, !mixerPaused, readsNames || keeping, !mixerAddress.isEmpty else { names?.cancel(); names = nil; return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.mixerPaused, self.readsNames || self.listens else { return }
            self.names?.cancel()
            let model = self.mixer
            let r = NativeReader(model, host: self.mixerAddress, port: self.namesPort) { [weak self] result in
                guard let self else { return }
                self.names = nil
                self.controller.settingsRead([:]); self.controller.selectionHeard(nil)
                if model == .cq { self.controller.clearSolos() }
                switch result {
                case .success(let s): self.namesRead(s)
                case .failure(let e):
                    self.namesFailed += 1
                    // Another firmware won't change its mind; a busy mixer might.
                    if e.code == .namesNotRead, self.namesFailed < 3 { return self.readNames(after: 5) }
                    if e.code != .mixerTaken { self.clear(.mixerTaken) } else { self.clear(.namesNotRead) }
                    self.report(e)
                    if e.code == .mixerTaken || e.code == .namesNotRead && self.keeping { self.readNames(after: 30) }
                }
            }
            r.keeps = self.keeping
            r.from = NativeReader.ownPort
            r.onSnapshot = { [weak self] in
                guard let self else { return }
                self.activity.record(.rx, .native, .poll, "\(model.name) snapshot", advanced: true)
                self.namesRead($0)
            }
            r.onMeter = { [weak self] packet in
                guard let self else { return }
                if model == .cq, let s = MixerSnapshot.cqSolos(packet) { self.controller.solosHeard(s) }
                else if self.showsMeters, let m = MixerMeters(packet, from: model) { self.controller.metersHeard(m) }
            }
            r.onFrame = { [weak self] frame in
                guard let self else { return }
                let raw = [frame.kind] + frame.body
                if model == .sq, let (c, on) = MixerSnapshot.solo(frame) {
                    self.activity.record(.rx, .native, .button, "\(ParamLookup.label(c, on: model, name: self.controller.name)) solo \(on ? "ON" : "OFF")", bytes: raw)
                    self.controller.soloHeard(c, on)
                } else if model == .sq, let n = MixerSnapshot.layerKey(frame) {
                    let letter = String(UnicodeScalar(UInt8(65 + n)))
                    self.activity.record(.rx, .native, .control, "SQ layer \(letter)", bytes: raw)
                    self.controller.layerKeyHeard(n)
                } else if model == .sq, let (s, c) = MixerSnapshot.selKey(frame) {
                    let who = c.map { ParamLookup.label($0, on: model, name: self.controller.name) } ?? "?"
                    self.activity.record(.rx, .native, .control, "SQ Sel strip \(s + 1) (\(who))", bytes: raw, advanced: true)
                    self.controller.selKeyHeard(strip: s, c)
                } else if model.selects, let c = MixerSnapshot.selected(frame) {
                    if c != self.controller.selected {
                        let text = c.map { "Selected \(ParamLookup.label($0, on: model, name: self.controller.name))" } ?? "Selection cleared"
                        self.activity.record(.rx, .native, .control, text, bytes: raw)
                    }
                    self.controller.selectionHeard(c)
                } else if let (s, c, v) = MixerSnapshot.changed(frame, on: model) {
                    self.activity.record(.rx, .native, .control, "\(ParamLookup.label(c, on: model, name: self.controller.name)) \(s.name) → \(s.text(v))", bytes: raw)
                    self.controller.settingHeard(s, c, v)
                }
            }
            self.names = r
            r.start()
        }
        namesAgain = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func namesRead(_ s: MixerSnapshot) {
        namesFailed = 0
        clearNameProblems()
        controller.mixerAuxes = s.auxes
        if s.rightHalves != controller.rightHalves { aroundLayersMove { controller.pairsHeard(s.rightHalves) } }
        let layers = s.layers
        if layers != controller.mixerLayers {
            layersFrom = mixerAddress
            if layout.followsMixer { aroundLayersMove { controller.layersHeard(layers) } } else { controller.layersHeard(layers) }
        }
        controller.settingsRead(keeping ? s.settings : [:])
        let l = readsNames ? s.labels : [:]
        if l != controller.mixerLabels { controller.mixerLabels = l; onChange() }
    }
    private var layersFrom = ""
    var namesPort = NativeReader.port           // changed by the tests
    var dmixPort = DMixLink.port                // changed by the tests
    var dmixWebPort = DMixMetersLink.port       // changed by the tests

    /// The layers in use, with each of the SQ's stereo pairs on one strip. What's
    /// saved doesn't know about pairs, so it suits any mixer and any scene.
    var layout: Layout {
        get { controller.layout }
        set {
            let l = newValue.dealt(from: [], to: controller.rightHalves, on: mixer)
            guard l != controller.layout else { return }
            controller.layout = l
            save(l.dealt(from: controller.rightHalves, to: [], on: mixer), mixer)
        }
    }
    var hasStandardLayers: Bool { layout.hasStandardLayers(for: mixer, without: controller.rightHalves) }
    /// Around every change of layers that comes from the mixer.
    var aroundLayersMove: (() -> Void) -> Void = { $0() }
    /// Each mixer's layout, once it has been read.
    private var layouts: [MixerModel: Layout] = [:]
    private func layout(of m: MixerModel) -> Layout {
        if let l = layouts[m] { return l }
        var l = Layout.standard(m)
        SafeFile.finish()
        do { l = try LayoutStore.load(m) }
        catch { LayoutStore.setAside(m); report(AppError(wrapping: error, as: .layoutUnreadable)) }
        layouts[m] = l
        return l
    }
    private func save(_ l: Layout, _ m: MixerModel) {
        layouts[m] = l
        SafeFile.later({ try LayoutStore.save(l, m) }) { [weak self] r in
            guard let self else { return }
            if case .failure(let e) = r { self.report(AppError(wrapping: e, as: .layoutNotSaved)) }
            else if self.mixer == m { self.clear(.layoutNotSaved); self.clear(.layoutUnreadable) }
        }
    }

    /// Everything that's set now, for both kinds of mixer.
    var configuration: Configuration {
        func setup(_ m: MixerModel) -> Configuration.Setup {
            .init(address: settings.string(forKey: key("mixerAddress", m)) ?? "",
                  faderLaw: settings.string(forKey: key("faderLaw", m)).flatMap(FaderLaw.init(rawValue:)),
                  readsNames: settings.object(forKey: key("readsNames", m)) as? Bool ?? true,
                  showsMeters: settings.object(forKey: key("showsMeters", m)) as? Bool ?? true, layout: layout(of: m))
        }
        return Configuration(mixer: mixer, midiChannel: chosenChannel, sqRack: sqRack ? true : nil, sq: setup(.sq), cq: setup(.cq), dmix: setup(.dmix)).tidied
    }
    /// All of it at once. With the same mixer, the connection and the faders carry on.
    func use(_ c: Configuration) {
        let old = configuration
        guard c != old else { return }
        let moves = c.mixer != old.mixer || c.setup(c.mixer).address != mixerAddress || c.mixer == .sq && c.midiChannel != old.midiChannel
        if moves { link.stop(); dmix.stop(); dmixMeters?.stop(); dmixMeters = nil }                // first, so nothing reaches the wrong mixer
        var new: [String: Any?] = ["mixer": c.mixer.rawValue, "midiChannel": c.midiChannel, "sqRack": c.sqRack ?? false]
        for m in MixerModel.allCases {
            let s = c.setup(m)
            new[key("mixerAddress", m)] = s.address
            new[key("faderLaw", m)] = .some(s.faderLaw?.rawValue)
            new[key("readsNames", m)] = s.readsNames
            new[key("showsMeters", m)] = s.showsMeters
            if s.layout != old.setup(m).layout { save(s.layout, m) }
        }
        settings.set(new)
        if moves { useMixer(); connectMixer(); return }
        controller.layout = layout(of: mixer).dealt(from: [], to: controller.rightHalves, on: mixer)
        controller.lawChoice = faderLaw
        controller.sqIsRack = mixer == .sq && sqRack
        if readsNames != old.setup(mixer).readsNames { readsNames = c.setup(mixer).readsNames } else { onChange() }
    }

    func start() {
        useMixer()

        controller.toMixer = { [weak self] in self?.link.send($0, key: $1) }
        controller.toDMix = { [weak self] p, v in self?.dmix.send(param: p, value: v) }
        controller.onWatchChange = { [weak self] params, chans in self?.dmix.watch(params: params, channels: chans) }
        controller.toSurface = { [weak self] bytes, key in
            guard let self else { return }
            if self.extenderOnNetwork { self.network.send(bytes, key: key) } else { self.surface.send(bytes, key: key) }
            if bytes.count == 2, bytes[0] == 0xD0 {
                self.onMeterStep(Int(bytes[1] >> 4), Int(bytes[1] & 0x0F))
            }
        }
        controller.onPaint = { [weak self] in self?.onSurfacePaint($0) }
        controller.toKeep = { [weak self] l in
            guard let self else { return }
            self.aroundLayersMove { self.layout = l }
        }
        controller.toSolo = { [weak self] c, on in
            guard let self else { return false }
            if self.mixer == .dmix {
                guard let raw = self.dmix.setSolo(c, on) else { return false }
                self.activity.record(.tx, .mixer, .button, "\(ParamLookup.label(c, on: .dmix, name: self.controller.name)) solo \(on ? "ON" : "OFF")", bytes: raw)
                return true
            }
            guard let r = self.names, r.keeps else { return false }
            if case .aux(let n) = c, n > self.controller.mixerAuxes ?? 0 { return false }
            guard r.solo(c, on) else { return false }
            let raw = self.mixer.place(c).map { p -> [UInt8] in
                self.mixer == .cq ? NativeRequest.toggleSolo(place: UInt8(p)).bytes : NativeRequest.solo(place: UInt8(p), on: on).bytes
            } ?? []
            self.activity.record(.tx, .native, .button, "\(ParamLookup.label(c, on: self.mixer, name: self.controller.name)) solo \(on ? "ON" : "OFF")", bytes: raw)
            return true
        }
        controller.toSelect = { [weak self] c, strip in
            guard let self else { return false }
            if self.mixer == .dmix {
                guard let ok = self.dmixMeters?.select(c), ok else { return false }
                self.activity.record(.tx, .native, .control, "Select \(ParamLookup.label(c, on: .dmix, name: self.controller.name))")
                return true
            }
            guard let r = self.names, r.keeps else { return false }
            if case .aux(let n) = c, n > self.controller.mixerAuxes ?? 0 { return false }
            guard r.select(c, strip: strip) else { return false }
            let raw = self.mixer.place(c).map { NativeRequest.select(strip: UInt8(strip), place: UInt8($0)).bytes } ?? []
            self.activity.record(.tx, .native, .control, "Select \(ParamLookup.label(c, on: self.mixer, name: self.controller.name)) (strip \(strip + 1))", bytes: raw)
            return true
        }
        controller.toShowLayer = { [weak self] l in
            guard let self, let r = self.names, r.keeps, r.showLayer(l) else { return false }
            let letter = String(UnicodeScalar(UInt8(65 + l)))
            self.activity.record(.tx, .native, .control, "SQ-Rack layer \(letter)", bytes: NativeRequest.layer(UInt8(l)).bytes)
            return true
        }
        controller.toSet = { [weak self] s, c, v in
            guard let self else { return false }
            if self.mixer == .dmix {
                guard let raw = self.dmix.setControl(s, c, v) else { return false }
                self.activity.record(.tx, .mixer, .control, "\(ParamLookup.label(c, on: .dmix, name: self.controller.name)) \(s.name) → \(s.text(v))", bytes: raw)
                return true
            }
            guard let r = self.names, r.keeps, r.set(s, c, v) else { return false }
            let raw: [UInt8] = {
                guard let p = self.mixer.place(c), let spot = s.spot(for: c, on: self.mixer) else { return [] }
                return NativeRequest.set(spot, place: UInt8(p), v).bytes
            }()
            self.activity.record(.tx, .native, .control, "\(ParamLookup.label(c, on: self.mixer, name: self.controller.name)) \(s.name) → \(s.text(v))", bytes: raw)
            return true
        }
        controller.onChange = { [weak self] in self?.onChange() }
        controller.onScene = { [weak self] in if let self, !self.keeping { self.readNames(after: 1.5) } }      // a scene can rename channels

        link.onUp = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("\(self.mixer.name) connected")
            self.activity.record(.sys, .bridge, .status, "\(self.mixer.name) connected (\(self.mixerAddress))")
            for c in [ErrorCode.mixerUnreachable, .offNetwork, .localNetworkDenied, .badAddress, .noAddress] { self.clear(c) }
            self.controller.mixerConnected()
            self.namesFailed = 0
            self.readNames()
        }
        link.from = MixerLink.ownPort
        link.onDown = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("\(self.mixer.name) disconnected")
            self.activity.record(.sys, .bridge, .status, "\(self.mixer.name) disconnected")
            self.controller.mixerDisconnected()
        }
        link.onBytes = { [weak self] in self?.controller.mixerSent($0) }
        link.onProblem = { [weak self] in self?.report($0) }

        dmix.from = DMixLink.ownPort
        dmix.onUp = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("dMix connected")
            self.activity.record(.sys, .bridge, .status, "dMix connected (\(self.mixerAddress))")
            for c in [ErrorCode.mixerUnreachable, .offNetwork, .localNetworkDenied, .badAddress, .noAddress] { self.clear(c) }
            self.dmixLastPing = self.clock
            self.dmix.readsNames = self.readsNames
            self.dmix.personalMixEnabled = self.personalMix.isActive
            self.dmix.activeAuxes = self.personalMix.subscribedAuxes
            self.controller.mixerConnected()
            self.personalMix.mixerConnectedChanged(true)
            self.syncDMixMeters()
        }
        dmix.onDown = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("dMix disconnected")
            self.activity.record(.sys, .bridge, .status, "dMix disconnected")
            self.controller.mixerDisconnected()
            self.personalMix.mixerConnectedChanged(false)
        }
        dmix.onReply = { [weak self] in self?.controller.dmixHeartbeat() }
        dmix.onParam = { [weak self] p, v, raw in self?.controller.paramHeard(p, v, rawBytes: raw) }
        dmix.onLabel = { [weak self] id, label in
            guard let self else { return }
            self.personalMix.labelHeard(id, label)
            if self.readsNames, self.controller.mixerLabels[id] != label { self.controller.mixerLabels[id] = label; self.onChange() }
        }
        dmix.onAuxLink = { [weak self] idx, mode in self?.personalMix.auxLinkHeard(idx, mode) }
        dmix.onAuxMaster = { [weak self] idx, db in self?.personalMix.auxMasterHeard(idx, db) }
        dmix.onAuxMute = { [weak self] idx, muted in self?.personalMix.auxMuteHeard(idx, muted) }
        dmix.onAuxSendLevel = { [weak self] ch, idx, db in self?.personalMix.auxSendLevelHeard(ch, idx, db) }
        dmix.onAuxSendMute = { [weak self] ch, idx, muted in self?.personalMix.auxSendMuteHeard(ch, idx, muted) }
        dmix.onAuxSendPan = { [weak self] ch, idx, pan in self?.personalMix.auxSendPanHeard(ch, idx, pan) }
        dmix.onSolo = { [weak self] c, on in
            guard let self else { return }
            self.activity.record(.rx, .mixer, .button, "\(ParamLookup.label(c, on: .dmix, name: self.controller.name)) solo \(on ? "ON" : "OFF")")
            self.controller.soloHeard(c, on)
        }
        dmix.onSetting = { [weak self] s, c, v in self?.controller.settingHeard(s, c, v) }
        dmix.onPairs = { [weak self] rights in
            guard let self else { return }
            self.personalMix.inputPairsHeard(rights)
            self.aroundLayersMove { self.controller.pairsHeard(rights) }
        }
        dmix.onScene = { [weak self] name in
            guard let self else { return }
            self.activity.record(.rx, .mixer, .scene, "Show/scene: \(name)")
        }
        dmix.onProblem = { [weak self] in self?.report($0) }

        // A port that's plugged in stays open, but counts only when the Extender isn't on the network.
        surface.onBytes = { [weak self] in if let self, !self.extenderOnNetwork { self.controller.surfaceSent($0) } }
        surface.onSendError = { [weak self] in if let self, !self.extenderOnNetwork { self.report($0) } }
        surface.onConnectionChange = { [weak self] in if let self, !self.extenderOnNetwork { self.surfaceChanged() } }
        network.onBytes = { [weak self] in self?.controller.surfaceSent($0) }
        network.onConnectionChange = { [weak self] in if let self, self.extenderOnNetwork { self.surfaceChanged() } }
        surface.exactName = extenderPort
        surface.surfaceModel = surfaceModel
        controller.surfaceModel = surfaceModel
        surfaceMissingSince = clock
        do { try surface.start() } catch { report(AppError(wrapping: error, as: .midiFailed)) }
        joinNetwork()
        connectMixer()
        ticker = Timer.common(0.05) { [weak self] in self?.tick() }
    }

    private func useMixer() {
        stopNames()
        clear(.layoutUnreadable); clear(.layoutNotSaved)
        let l = layout(of: mixer)
        controller.midiChannel = midiChannel
        controller.lawChoice = faderLaw
        controller.needsTouch = needsTouch
        controller.showLocked = showLocked
        controller.mixerPaused = mixerPaused
        controller.use(mixer, layout: l)
        controller.sqIsRack = mixer == .sq && sqRack
    }

    func syncDMixMeters() {
        let want = mixer == .dmix && !mixerPaused && !mixerAddress.isEmpty && (controller.surfaceOnline || personalMix.isActive)
        if want {
            if dmixMeters == nil {
                let m = DMixMetersLink()
                m.onMeter = { [weak self] meters in
                    guard let self else { return }
                    self.personalMix.metersHeard(meters)
                    if self.showsMeters { self.controller.metersHeard(meters) }
                }
                m.onSelected = { [weak self] c in
                    guard let self else { return }
                    self.controller.selectionHeard(c)
                }
                dmixMeters = m
                m.start(host: mixerAddress, port: dmixWebPort)
            }
        } else if let m = dmixMeters {
            dmixMeters = nil
            m.stop()
        }
    }

    private func connectMixer() {
        for c in [ErrorCode.mixerUnreachable, .offNetwork, .mixerSilent, .mixerBusy, .badAddress, .noAddress, .localNetworkDenied] { clear(c) }
        silentRestarts = 0
        stopNames()                                 // the address may be another mixer's
        if !controller.rightHalves.isEmpty { aroundLayersMove { controller.pairsHeard([]) } }
        // The same mixer's layers stay in use until it sends them again, so the faders don't run off and back.
        if !controller.mixerLayers.isEmpty, layersFrom != mixerAddress { aroundLayersMove { controller.layersHeard([]) } }
        if mixerPaused { link.stop(); dmix.stop(); syncDMixMeters(); onChange(); return }
        if mixerAddress.isEmpty {
            link.stop(); dmix.stop(); syncDMixMeters()
            report(AppError(.noAddress))
        } else if mixer == .dmix {
            link.stop()
            dmix.readsNames = readsNames
            dmix.start(host: mixerAddress, port: dmixPort)
            syncDMixMeters()
        } else {
            dmix.stop(); syncDMixMeters()
            link.start(host: mixerAddress)
        }
        onChange()
    }

    private func surfaceChanged() {
        if hasSurface {
            surfaceMissingSince = nil
            clear(.extenderNotFound); clear(.extenderSendFailed); if hasExtender { clear(.extenderNoAnswer) }
            if !controller.surfaceOnline {
                activity.record(.sys, .bridge, .status, "Surface connected (\(extenderName ?? "Virtual Surface"))")
                controller.surfaceConnected()
            } else { controller.repaintAll() }
            if controller.mixerOnline, mixer.usesMIDI, listens != keeping || (listens && names == nil) { namesFailed = 0; readNames() }
        } else {
            surfaceMissingSince = clock
            if controller.surfaceOnline {
                activity.record(.sys, .bridge, .status, "Surface disconnected")
                controller.surfaceDisconnected()
            }
        }
        syncDMixMeters()
        onChange()
    }

    private func tick() {
        controller.tick()
        personalMix.tick()
        if controller.mixerOnline {
            if mixer == .dmix {
                if clock - dmixLastPing >= 5 { dmixLastPing = clock; dmix.ping() }
                if silentRestarts > 0 || problems[.mixerBusy] != nil || problems[.mixerSilent] != nil {
                    silentRestarts = 0
                    clear(.mixerSilent); clear(.mixerBusy)
                }
            } else {
                if listens != keeping { namesFailed = 0; readNames() }
                if controller.silentFor > Self.silentAfter {
                    report(AppError(.mixerSilent, "\(mixerAddress), MIDI channel \(midiChannel): no reply for \(Int(controller.silentFor)) seconds"))
                    silentRestarts += 1
                    link.restart(after: min(Double(silentRestarts), 5))
                } else if controller.askedSince == nil, silentRestarts > 0 || problems[.mixerBusy] != nil || problems[.mixerSilent] != nil {
                    silentRestarts = 0
                    clear(.mixerSilent); clear(.mixerBusy)
                }
            }
        }
        guard let since = surfaceMissingSince, clock - since > Self.missingAfter else { return }
        if extenderOnNetwork {
            if problems[.extenderNoAnswer] == nil, problems[.extenderBadAddress] == nil { report(AppError(.extenderNoAnswer, "\(extenderAddress): \(network.why)")) }
        } else if problems[.extenderNotFound] == nil, problems[.midiFailed] == nil {
            report(AppError(.extenderNotFound, "MIDI ports: " + (SurfaceMIDI.portNames().joined(separator: ", ").nonEmpty ?? "none")))
        }
    }

    func reconnect() {
        if extenderOnNetwork { network.reconnect() } else { surface.reconnect() }
        if mixerPaused { mixerPaused = false } else { connectMixer() }
    }

    /// Dark displays and buttons when the app quits. The faders don't move.
    func stop() {
        ticker?.invalidate(); ticker = nil
        controller.surfaceDisconnected()            // lets go of any held SoftKey
        let dark = Controller.blank(model: surfaceModel).filter { !($0.first.map { $0 & 0xF0 == 0xE0 } ?? true) }
        if extenderOnNetwork { network.stop(after: dark) } else { for m in dark { surface.sendNow(m) } }
        stopNames()
        link.stop()
        dmix.stop()
        dmixMeters?.stop(); dmixMeters = nil
        SafeFile.finish()
    }

    func report(_ e: AppError, logged: Bool = false) {
        if problems[e.code] == nil, !logged {
            ErrorReporter.log(e)        // once, not on every retry
            activity.record(.sys, .bridge, .status, "\(e.code.rawValue): \(e.code.summary)")
        }
        problems[e.code] = e
        onChange()
    }
    func clear(_ c: ErrorCode) { if problems.removeValue(forKey: c) != nil { onChange() } }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
