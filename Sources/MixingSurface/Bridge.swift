import Foundation

/// Where the app appears on macOS.
enum AppPresence: String, CaseIterable {
    case menuBar, dock, both

    var title: String {
        switch self {
        case .menuBar: return "Menu Bar Only"
        case .dock: return "Dock Only"
        case .both: return "Dock and Menu Bar"
        }
    }
    var showsInDock: Bool { self == .dock || self == .both }
    var showsInMenuBar: Bool { self == .menuBar || self == .both }
}

/// Joins the parts: settings, the network link, the Extender's MIDI port and
/// the controller. Everything here runs on the main thread.
final class Bridge {
    let controller = Controller()
    let link = MixerLink()
    let surface = SurfaceMIDI()
    var onChange: () -> Void = {}
    var onSurfacePaint: ([StripView]) -> Void = { _ in }
    var onMeterStep: (Int, Int) -> Void = { _, _ in }
    var virtualSurfaceOpen = false { didSet { if virtualSurfaceOpen != oldValue { surfaceChanged() } } }
    private var hasSurface: Bool { surface.isConnected || virtualSurfaceOpen }
    private(set) var problems: [ErrorCode: AppError] = [:]

    private let defaults = UserDefaults.standard
    private var ticker: Timer?
    private var surfaceMissingSince: TimeInterval?
    private var silentRestarts = 0
    private var names: NativeReader?
    private var namesAgain: DispatchWorkItem?
    private var namesFailed = 0
    private var keeping = false
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static let silentAfter: TimeInterval = 5
    static let missingAfter: TimeInterval = 4

    /// Which mixer the Extender controls. Each keeps its own address, fader
    /// law, layers and names.
    var mixer: MixerModel {
        get { defaults.string(forKey: "mixer").flatMap(MixerModel.init(rawValue:)) ?? .sq }
        set {
            guard newValue != mixer else { return }
            link.stop()                     // first, so nothing reaches the wrong mixer
            defaults.set(newValue.rawValue, forKey: "mixer")
            useMixer()
            connectMixer()
        }
    }
    private func key(_ k: String) -> String { mixer == .sq ? k : k + "-" + mixer.rawValue }

    var mixerAddress: String {
        get { defaults.string(forKey: key("mixerAddress")) ?? "" }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard v != mixerAddress else { return }
            defaults.set(v, forKey: key("mixerAddress"))
            connectMixer()
        }
    }
    var midiChannel: Int {
        get { if let c = mixer.fixedMIDIChannel { return c }; let c = defaults.integer(forKey: "midiChannel"); return (1...16).contains(c) ? c : 1 }
        set {
            guard mixer.fixedMIDIChannel == nil, newValue != midiChannel else { return }
            defaults.set(newValue, forKey: "midiChannel")
            controller.midiChannel = midiChannel
            link.restart(after: 0.1)
        }
    }
    /// Nil is automatic.
    var faderLaw: FaderLaw? {
        get { defaults.string(forKey: key("faderLaw")).flatMap(FaderLaw.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: key("faderLaw")); controller.lawChoice = newValue }
    }
    var extenderPort: String? {
        get { defaults.string(forKey: "extenderPort") }
        set { defaults.set(newValue, forKey: "extenderPort"); surface.exactName = newValue }
    }
    var appPresence: AppPresence {
        get { defaults.string(forKey: "appPresence").flatMap(AppPresence.init(rawValue:)) ?? .menuBar }
        set {
            guard newValue != appPresence else { return }
            defaults.set(newValue.rawValue, forKey: "appPresence")
            onChange()
        }
    }
    /// Names (and colours on an SQ), over the mixer's own undocumented protocol.
    /// On a CQ it decides about meters and opening channels too, because staying connected
    /// keeps CQ MixPad on a computer out.
    var readsNames: Bool {
        get { defaults.object(forKey: key("readsNames")) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: key("readsNames"))
            stopNames()
            controller.mixerLabels = [:]
            if controller.mixerOnline { readNames() }
            onChange()
        }
    }

    /// Levels on the Extender's meters. While it's plugged in this keeps one of
    /// the mixer's app connections open.
    var showsMeters: Bool {
        get { defaults.object(forKey: key("showsMeters")) as? Bool ?? true }
        set { defaults.set(newValue, forKey: key("showsMeters")); onChange() }        // the next tick acts on it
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
            r.onSnapshot = { [weak self] in self?.namesRead($0) }
            r.onMeter = { [weak self] packet in
                guard let self else { return }
                if model == .cq, let s = MixerSnapshot.cqSolos(packet) { self.controller.solosHeard(s) }
                else if self.showsMeters, let m = MixerMeters(packet, from: model) { self.controller.metersHeard(m) }
            }
            r.onFrame = { [weak self] in if model == .sq, let (c, on) = MixerSnapshot.solo($0) { self?.controller.soloHeard(c, on) }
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
        controller.settingsRead(keeping ? s.settings : [:])
        let l = readsNames ? s.labels : [:]
        if l != controller.mixerLabels { controller.mixerLabels = l; onChange() }
    }
    var namesPort = NativeReader.port           // changed by the tests

    var layout: Layout {
        get { controller.layout }
        set {
            guard newValue != controller.layout else { return }
            controller.layout = newValue
            do { try LayoutStore.save(newValue, mixer); clear(.layoutNotSaved); clear(.layoutUnreadable) }
            catch { report(AppError(wrapping: error, as: .layoutNotSaved)) }
        }
    }

    func start() {
        useMixer()

        controller.toMixer = { [weak self] in self?.link.send($0, key: $1) }
        controller.toSurface = { [weak self] bytes, key in
            guard let self else { return }
            self.surface.send(bytes, key: key)
            if bytes.count == 2, bytes[0] == 0xD0 {
                self.onMeterStep(Int(bytes[1] >> 4), Int(bytes[1] & 0x0F))
            }
        }
        controller.onPaint = { [weak self] in self?.onSurfacePaint($0) }
        controller.toSolo = { [weak self] c, on in
            guard let self, let r = self.names, r.keeps else { return false }
            if case .aux(let n) = c, n > self.controller.mixerAuxes ?? 0 { return false }
            return r.solo(c, on)
        }
        controller.toSelect = { [weak self] c in
            guard let self, let r = self.names, r.keeps else { return false }
            if case .aux(let n) = c, n > self.controller.mixerAuxes ?? 0 { return false }
            return r.select(c)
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
            for c in [ErrorCode.mixerUnreachable, .localNetworkDenied, .badAddress, .noAddress] { self.clear(c) }
            self.controller.mixerConnected()
            self.namesFailed = 0
            self.readNames()
        }
        link.onDown = { [weak self] in
            guard let self else { return }
            ErrorReporter.note("\(self.mixer.name) disconnected")
            self.controller.mixerDisconnected()
        }
        link.onBytes = { [weak self] in self?.controller.mixerSent($0) }
        link.onProblem = { [weak self] in self?.report($0) }

        surface.onBytes = { [weak self] in self?.controller.surfaceSent($0) }
        surface.onSendError = { [weak self] in self?.report($0) }
        surface.onConnectionChange = { [weak self] in self?.surfaceChanged() }
        surface.exactName = extenderPort
        surfaceMissingSince = clock
        do { try surface.start() } catch { report(AppError(wrapping: error, as: .midiFailed)) }
        connectMixer()
        ticker = Timer.common(0.05) { [weak self] in self?.tick() }
    }

    private func useMixer() {
        stopNames()
        clear(.layoutUnreadable); clear(.layoutNotSaved)
        var l = Layout.standard(mixer)
        do { l = try LayoutStore.load(mixer) }
        catch { LayoutStore.setAside(mixer); report(AppError(wrapping: error, as: .layoutUnreadable)) }
        controller.midiChannel = midiChannel
        controller.lawChoice = faderLaw
        controller.use(mixer, layout: l)
    }

    private func connectMixer() {
        for c in [ErrorCode.mixerUnreachable, .mixerSilent, .mixerBusy, .badAddress, .noAddress, .localNetworkDenied] { clear(c) }
        silentRestarts = 0
        stopNames()                                 // the address may be another mixer's
        if mixerAddress.isEmpty { link.stop(); report(AppError(.noAddress)) } else { link.start(host: mixerAddress) }
        onChange()
    }

    private func surfaceChanged() {
        if hasSurface {
            surfaceMissingSince = nil
            clear(.extenderNotFound); clear(.extenderSendFailed)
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
        if let since = surfaceMissingSince, clock - since > Self.missingAfter, problems[.extenderNotFound] == nil, problems[.midiFailed] == nil {
            report(AppError(.extenderNotFound, "MIDI ports: " + (SurfaceMIDI.portNames().joined(separator: ", ").nonEmpty ?? "none")))
        }
    }

    func reconnect() {
        surface.reconnect()
        connectMixer()
    }

    /// Dark displays and buttons when the app quits. The faders don't move.
    func stop() {
        ticker?.invalidate(); ticker = nil
        controller.surfaceDisconnected()            // lets go of any held SoftKey
        for m in Controller.blank() where !(m.first.map { $0 & 0xF0 == 0xE0 } ?? true) { surface.sendNow(m) }
        stopNames()
        link.stop()
    }

    private func report(_ e: AppError) {
        if problems[e.code] == nil { ErrorReporter.log(e) }     // once, not on every retry
        problems[e.code] = e
        onChange()
    }
    private func clear(_ c: ErrorCode) { if problems.removeValue(forKey: c) != nil { onChange() } }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
