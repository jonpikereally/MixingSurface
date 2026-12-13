import Foundation

/// Joins the parts: settings, the network link, the Extender's MIDI port and
/// the controller. Everything here runs on the main thread.
final class Bridge {
    let controller = Controller()
    let link = MixerLink()
    let surface = SurfaceMIDI()
    var onChange: () -> Void = {}
    private(set) var problems: [ErrorCode: AppError] = [:]

    private let defaults = UserDefaults.standard
    private var ticker: Timer?
    private var surfaceMissingSince: TimeInterval?
    private var silentRestarts = 0
    private var names: NativeReader?
    private var namesAgain: DispatchWorkItem?
    private var namesFailed = 0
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
    /// Off until it has been tried on a real mixer: it uses the SQ's own,
    /// undocumented protocol. It only reads.
    var readsNames: Bool {
        get { mixer == .sq && defaults.bool(forKey: "readsNames") }
        set {
            defaults.set(newValue, forKey: "readsNames")
            stopNames()
            controller.mixerNames = [:]
            if newValue, controller.mixerOnline { readNames() }
            onChange()
        }
    }

    private func stopNames() {
        namesAgain?.cancel(); namesAgain = nil
        names?.cancel(); names = nil
        namesFailed = 0
        clear(.namesNotRead); clear(.namesUnknownFormat)
    }

    /// Connects for a moment, reads the names and leaves.
    private func readNames(after delay: TimeInterval = 0) {
        guard readsNames, !mixerAddress.isEmpty else { return }
        namesAgain?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.readsNames else { return }
            self.names?.cancel()
            let r = NativeReader(host: self.mixerAddress, port: self.namesPort) { [weak self] result in
                guard let self else { return }
                self.names = nil
                switch result {
                case .success(let s):
                    self.namesFailed = 0
                    self.clear(.namesNotRead); self.clear(.namesUnknownFormat)
                    self.controller.mixerNames = s.names
                    self.onChange()
                case .failure(let e):
                    self.namesFailed += 1
                    // Another firmware won't change its mind; a busy mixer might.
                    if e.code == .namesNotRead, self.namesFailed < 3 { self.readNames(after: 5) } else { self.report(e) }
                }
            }
            self.names = r
            r.start()
        }
        namesAgain = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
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
        controller.toSurface = { [weak self] in self?.surface.send($0, key: $1) }
        controller.onChange = { [weak self] in self?.onChange() }
        controller.onScene = { [weak self] in self?.readNames(after: 1.5) }      // a scene can rename channels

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
        if mixerAddress.isEmpty { link.stop(); report(AppError(.noAddress)) } else { link.start(host: mixerAddress) }
        onChange()
    }

    private func surfaceChanged() {
        if surface.isConnected {
            surfaceMissingSince = nil
            clear(.extenderNotFound); clear(.extenderSendFailed)
            controller.surfaceConnected()
        } else {
            surfaceMissingSince = clock
            controller.surfaceDisconnected()
        }
        onChange()
    }

    private func tick() {
        controller.tick()
        if controller.mixerOnline {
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
