import Foundation

/// Joins the parts: settings, the network link, the Extender's MIDI port and
/// the controller. Everything here runs on the main thread.
final class Bridge {
    let controller = Controller()
    let link = MixerLink()
    let surface = SurfaceMIDI(), network = NetworkExtender()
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
    private var names: NativeReader?
    private var namesAgain: DispatchWorkItem?
    private var namesFailed = 0
    private var keeping = false
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(_ settings: SettingsStore = UserDefaults.standard) { self.settings = settings }

    static let silentAfter: TimeInterval = 5
    static let missingAfter: TimeInterval = 4

    /// Which mixer the Extender controls. Each keeps its own address, fader
    /// law, layers and names.
    var mixer: MixerModel {
        get { settings.string(forKey: "mixer").flatMap(MixerModel.init(rawValue:)) ?? .sq }
        set {
            guard newValue != mixer else { return }
            link.stop()                     // first, so nothing reaches the wrong mixer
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
        get { mixer == .cq ? .cq : sqRack ? .sqRack : .sq }
        set {
            if newValue != .cq, sqRack != (newValue == .sqRack) { sqRack = newValue == .sqRack }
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
        guard readsNames || keeping, !mixerAddress.isEmpty else { names?.cancel(); names = nil; return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.readsNames || self.listens else { return }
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
            r.onSnapshot = { [weak self] in self?.namesRead($0) }
            r.onMeter = { [weak self] packet in
                guard let self else { return }
                if model == .cq, let s = MixerSnapshot.cqSolos(packet) { self.controller.solosHeard(s) }
                else if self.showsMeters, let m = MixerMeters(packet, from: model) { self.controller.metersHeard(m) }
            }
            r.onFrame = { [weak self] in if model == .sq, let (c, on) = MixerSnapshot.solo($0) { self?.controller.soloHeard(c, on) }
                else if model == .sq, let n = MixerSnapshot.layerKey($0) { self?.controller.layerKeyHeard(n) }
                else if model == .sq, let (s, c) = MixerSnapshot.selKey($0) { self?.controller.selKeyHeard(strip: s, c) }
                else if model.selects, let c = MixerSnapshot.selected($0) { self?.controller.selectionHeard(c) }
                else if let (s, c, v) = MixerSnapshot.changed($0, on: model) { self?.controller.settingHeard(s, c, v) } }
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
        return Configuration(mixer: mixer, midiChannel: chosenChannel, sqRack: sqRack ? true : nil, sq: setup(.sq), cq: setup(.cq)).tidied
    }
    /// All of it at once. With the same mixer, the connection and the faders carry on.
    func use(_ c: Configuration) {
        let old = configuration
        guard c != old else { return }
        let moves = c.mixer != old.mixer || c.setup(c.mixer).address != mixerAddress || c.mixer == .sq && c.midiChannel != old.midiChannel
        if moves { link.stop() }                // first, so nothing reaches the wrong mixer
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
            guard let self, let r = self.names, r.keeps else { return false }
            if case .aux(let n) = c, n > self.controller.mixerAuxes ?? 0 { return false }
            return r.solo(c, on)
        }
        controller.toSelect = { [weak self] c, strip in
            guard let self, let r = self.names, r.keeps else { return false }
            if case .aux(let n) = c, n > self.controller.mixerAuxes ?? 0 { return false }
            return r.select(c, strip: strip)
        }
        controller.toShowLayer = { [weak self] l in
            guard let r = self?.names, r.keeps else { return false }
            return r.showLayer(l)
        }
        controller.toSet = { [weak self] s, c, v in
            guard let r = self?.names, r.keeps else { return false }
            return r.set(s, c, v)
        }
        controller.onChange = { [weak self] in self?.onChange() }
        controller.onScene = { [weak self] in if let self, !self.keeping { self.readNames(after: 1.5) } }      // a scene can rename channels

        link.onUp = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("\(self.mixer.name) connected")
            for c in [ErrorCode.mixerUnreachable, .offNetwork, .localNetworkDenied, .badAddress, .noAddress] { self.clear(c) }
            self.controller.mixerConnected()
            self.namesFailed = 0
            self.readNames()
        }
        link.from = MixerLink.ownPort
        link.onDown = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("\(self.mixer.name) disconnected")
            self.controller.mixerDisconnected()
        }
        link.onBytes = { [weak self] in self?.controller.mixerSent($0) }
        link.onProblem = { [weak self] in self?.report($0) }

        // A port that's plugged in stays open, but counts only when the Extender isn't on the network.
        surface.onBytes = { [weak self] in if let self, !self.extenderOnNetwork { self.controller.surfaceSent($0) } }
        surface.onSendError = { [weak self] in if let self, !self.extenderOnNetwork { self.report($0) } }
        surface.onConnectionChange = { [weak self] in if let self, !self.extenderOnNetwork { self.surfaceChanged() } }
        network.onBytes = { [weak self] in self?.controller.surfaceSent($0) }
        network.onConnectionChange = { [weak self] in if let self, self.extenderOnNetwork { self.surfaceChanged() } }
        surface.exactName = extenderPort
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
        controller.use(mixer, layout: l)
        controller.sqIsRack = mixer == .sq && sqRack
    }

    private func connectMixer() {
        for c in [ErrorCode.mixerUnreachable, .offNetwork, .mixerSilent, .mixerBusy, .badAddress, .noAddress, .localNetworkDenied] { clear(c) }
        silentRestarts = 0
        stopNames()                                 // the address may be another mixer's
        if !controller.rightHalves.isEmpty { aroundLayersMove { controller.pairsHeard([]) } }
        // The same mixer's layers stay in use until it sends them again, so the faders don't run off and back.
        if !controller.mixerLayers.isEmpty, layersFrom != mixerAddress { aroundLayersMove { controller.layersHeard([]) } }
        if mixerAddress.isEmpty { link.stop(); report(AppError(.noAddress)) } else { link.start(host: mixerAddress) }
        onChange()
    }

    private func surfaceChanged() {
        if hasSurface {
            surfaceMissingSince = nil
            clear(.extenderNotFound); clear(.extenderSendFailed); if hasExtender { clear(.extenderNoAnswer) }
            if !controller.surfaceOnline { controller.surfaceConnected() }
            else { controller.repaintAll() }
            if controller.mixerOnline, listens != keeping || (listens && names == nil) { namesFailed = 0; readNames() }
        } else {
            surfaceMissingSince = clock
            if controller.surfaceOnline { controller.surfaceDisconnected() }
        }
        onChange()
    }

    private func tick() {
        controller.tick()
        if controller.mixerOnline {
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
        guard let since = surfaceMissingSince, clock - since > Self.missingAfter else { return }
        if extenderOnNetwork {
            if problems[.extenderNoAnswer] == nil, problems[.extenderBadAddress] == nil { report(AppError(.extenderNoAnswer, "\(extenderAddress): \(network.why)")) }
        } else if problems[.extenderNotFound] == nil, problems[.midiFailed] == nil {
            report(AppError(.extenderNotFound, "MIDI ports: " + (SurfaceMIDI.portNames().joined(separator: ", ").nonEmpty ?? "none")))
        }
    }

    func reconnect() {
        if extenderOnNetwork { network.reconnect() } else { surface.reconnect() }
        connectMixer()
    }

    /// Dark displays and buttons when the app quits. The faders don't move.
    func stop() {
        ticker?.invalidate(); ticker = nil
        controller.surfaceDisconnected()            // lets go of any held SoftKey
        let dark = Controller.blank().filter { !($0.first.map { $0 & 0xF0 == 0xE0 } ?? true) }
        if extenderOnNetwork { network.stop(after: dark) } else { for m in dark { surface.sendNow(m) } }
        stopNames()
        link.stop()
        SafeFile.finish()
    }

    func report(_ e: AppError, logged: Bool = false) {
        if problems[e.code] == nil, !logged { ErrorReporter.log(e) }        // once, not on every retry
        problems[e.code] = e
        onChange()
    }
    func clear(_ c: ErrorCode) { if problems.removeValue(forKey: c) != nil { onChange() } }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
