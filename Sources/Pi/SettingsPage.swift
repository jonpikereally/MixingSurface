import Foundation

/// What the settings page shows, and everything it may change. The same choices
/// as the Mac's Settings window. Main thread only, and no sockets, so the tests
/// can drive it. None of this sends anything to the mixer's faders or mutes.
final class SettingsPage {
    let saved: Configurations
    var webPort: UInt16 = 80
    private let bridge: Bridge, finder: MixerFinder

    init(_ bridge: Bridge, finder: MixerFinder = MixerFinder()) {
        self.bridge = bridge; self.finder = finder
        saved = Configurations(bridge)
        saved.refresh()
    }

    // MARK: What it shows

    struct Problem: Encodable {
        let code, summary, hint, details: String
        init(_ e: AppError) { code = e.code.rawValue; summary = e.code.summary; hint = e.code.hint; details = ErrorReporter.details(e) }
    }
    struct Pick: Encodable { let id, name: String }
    struct MakePick: Encodable { let id, name: String; let profiles: [Pick] }
    struct ChannelPick: Encodable { let id, name: String, mixerName: String?, mixerColour: Int? }
    struct Found: Encodable { let mixer, name, address: String }
    struct SavedOne: Encodable { let name, mixer, address: String, current, changed, leaves: Bool }
    struct PartRow: Encodable { let id, title, summary: String }
    struct Words: Encodable { let mixer, strips, readNames, readNamesNote, meters, metersNote, softKeys, softKeysNote, keepLR, keepLRNote, follow, followNote, jobs, jobsNote, pages, pagesNote, needsTouch, needsTouchNote, showLock, showLockNote, pause, resume, pauseNote: String }
    struct MonitorState: Encodable { let events: [ActivityEvent], rate: Int, lastActivity: String?, scene: Int?, total: Int }
    /// Inputs, or auxes and LR: the pages of one that's open, and what its knobs can do.
    struct PagesRow: Encodable { let set, title: String, standard: Bool, pages: [ChannelPage], choices: [Pick] }
    /// One of Buttons and Knobs: `key` as `Gesture.key`, `job` as `StripJob`.
    struct JobRow: Encodable { let key, title, job, standard: String }
    struct State: Encodable {
        let version, built, mixer, make, format, mixerName, address: String
        let makes: [MakePick]
        let online, paused, showLocked: Bool, law: String, lawChoice: String, hasFaderLaw: Bool, midiChannel: Int, midiChannelFixed: Bool
        let scene: Int?, rate: Int, lastActivity: String?
        let extender: String?, extenderPorts: [String], extenderPort: String
        let surfaceModel: String, surfaceModels: [Pick]
        let layer: Int, sends: String?
        let needsTouch, readsNames, showsMeters, metersAllowed, softKeys, hasSoftKeys, keepLR, standardLayers: Bool
        /// Wanted, and whether `layers` are the mixer's own now.
        let follow, followsMixer: Bool
        /// What stealing the SQ's layers would do; nil when there are none to steal.
        let steal: String?
        let layers: [Layout.Layer], layerHeads, layerTitles, recs: [String], buses: [String], labels: [String: Layout.Label]
        let channels: [ChannelPick], busNames: [Pick], colours: [String]
        let jobs: [JobRow], jobChoices: [Pick]
        let channelPages: [PagesRow], mostPages: Int
        let spilled: String?
        let configurations: [SavedOne]
        let configurationParts: [PartRow]
        let searching: Bool, found: [Found], searchProblem: Problem?
        let problems: [Problem], noAnswer, notMade: Problem, errorList: String
        let words: Words
        let personalMix: PersonalMix.EngineerState
        var refused: Problem?
    }

    func state(refused: AppError? = nil) -> State {
        let m = bridge.mixer, l = bridge.layout, c = bridge.controller
        let now = saved.current, changed = saved.isChanged
        return State(
            version: AppVersion.version, built: AppVersion.built, mixer: m.rawValue, make: bridge.format.make.rawValue, format: bridge.format.rawValue, mixerName: m.name, address: bridge.mixerAddress,
            makes: MixerMake.allCases.map { mk in MakePick(id: mk.rawValue, name: mk.title, profiles: mk.formats.map { Pick(id: $0.rawValue, name: $0.shortTitle) }) },
            online: c.mixerOnline, paused: bridge.mixerPaused, showLocked: bridge.showLocked, law: c.law.rawValue, lawChoice: bridge.faderLaw?.rawValue ?? "automatic", hasFaderLaw: m.hasFaderLaw,
            midiChannel: bridge.midiChannel, midiChannelFixed: m.fixedMIDIChannel != nil,
            scene: c.currentScene, rate: bridge.activity.rate(), lastActivity: bridge.activity.lastActivityText(),
            extender: bridge.surface.portName, extenderPorts: SurfaceMIDI.portNames(), extenderPort: bridge.extenderPort ?? "",
            surfaceModel: bridge.surfaceModel.rawValue,
            surfaceModels: SurfaceModel.allCases.map { Pick(id: $0.rawValue, name: $0.title) },
            layer: c.layer, sends: c.bus.map(m.busName),
            needsTouch: bridge.needsTouch, readsNames: bridge.readsNames, showsMeters: bridge.showsMeters, metersAllowed: m != .cq || bridge.readsNames,
            softKeys: l.soloPressesSoftKeys, hasSoftKeys: m.softKeys > 0, keepLR: l.keepLROnStrip8, standardLayers: bridge.hasStandardLayers,
            follow: l.followsMixer && m == .sq, followsMixer: c.followsMixer,
            steal: c.stealable?.explained(keepLR: l.keepLROnStrip8) { id in m.channel(id).map(c.name) ?? id },
            layers: c.layers, layerHeads: c.layers.indices.map(c.layerHead), layerTitles: c.layers.indices.map(c.layerTitle), recs: (0..<MCU.strips).map(c.recTag), buses: l.buses, labels: l.labels,
            channels: m.channels.map { .init(id: $0.id, name: m.defaultName($0), mixerName: c.mixerLabels[$0.id]?.name.nonEmpty, mixerColour: c.mixerLabels[$0.id]?.colour) },
            busNames: m.buses.map { .init(id: $0.id, name: m.busName($0)) }, colours: Layout.colours,
            jobs: Gesture.all.map { .init(key: $0.key, title: $0.title, job: l.job($0, on: m).rawValue, standard: m.standardJob($0).rawValue) },
            jobChoices: m.jobs.map { .init(id: $0.rawValue, name: $0.title) },
            channelPages: PageSet.allCases.map { p in
                .init(set: p.rawValue, title: p.title, standard: l.hasStandardPages(p), pages: l.channelPages(p, on: m),
                      choices: KnobItem.list(for: p, on: m).map { .init(id: $0.id, name: $0.title) })
            },
            mostPages: ChannelPage.most,
            spilled: c.spilled.map(c.name),
            configurations: saved.list.map { .init(name: $0.name, mixer: $0.mixer?.name ?? "", address: $0.address, current: $0.name == now, changed: $0.name == now && changed, leaves: saved.leavesMixer($0)) },
            configurationParts: ConfigurationPart.allCases.map { .init(id: $0.rawValue, title: $0.title, summary: $0.summary) },
            searching: finder.searching, found: finder.found.map { .init(mixer: $0.model.rawValue, name: $0.name, address: $0.address) },
            searchProblem: finder.problem.map(Problem.init),
            problems: bridge.problems.values.sorted { $0.code.rawValue < $1.code.rawValue }.map(Problem.init),
            noAnswer: Problem(AppError(.pageNoAnswer)), notMade: Problem(AppError(.changeRefused)), errorList: ErrorReporter.listPage,
            words: Words(mixer: bridge.format.note, strips: m.stripsNote(followingMixer: l.followsMixer && m == .sq), readNames: m.readNamesTitle, readNamesNote: m.readNamesNote,
                         meters: m.metersTitle, metersNote: m.metersNote, softKeys: m.softKeysTitle, softKeysNote: MixerModel.softKeysNote,
                         keepLR: Layout.keepLRTitle, keepLRNote: l.keepLRNote, follow: Layout.followTitle,
                         followNote: l.followsMixer && !c.followsMixer ? Layout.followWaiting : Layout.followNote,
                         jobs: MixerModel.jobsTitle, jobsNote: m.jobsNote, pages: Layout.pagesTitle, pagesNote: Layout.pagesNote,
                         needsTouch: Bridge.needsTouchTitle, needsTouchNote: Bridge.needsTouchNote,
                         showLock: Bridge.showLockTitle, showLockNote: Bridge.showLockNote,
                         pause: Bridge.pauseTitle, resume: Bridge.resumeTitle, pauseNote: Bridge.pauseNote),
            personalMix: bridge.personalMix.engineerState(serverPort: webPort),
            refused: refused.map(Problem.init))
    }

    func monitorState(advanced: Bool) -> MonitorState {
        let a = bridge.activity
        let list = Array(a.events(advanced: advanced).suffix(advanced ? 250 : 200))
        return MonitorState(events: list, rate: a.rate(), lastActivity: a.lastActivityText(),
                            scene: bridge.controller.currentScene, total: a.totalCount)
    }

    // MARK: What it may change

    /// One change. `mixer` is the kind the page was showing: if another phone has
    /// switched it since, the change was meant for something else.
    struct Change: Decodable {
        var what: String, mixer: String? = nil
        var text: String? = nil, number: Int? = nil, on: Bool? = nil
        var layer: Int? = nil, strip: Int? = nil, channel: String? = nil, name: String? = nil, colour: Int? = nil, bus: String? = nil
        var job: String? = nil
        var parts: [String]? = nil
    }

    private func parseParts(_ raw: [String]?, for what: String) -> Result<Set<ConfigurationPart>, AppError> {
        guard let raw else { return .success(ConfigurationPart.all) }
        guard !raw.isEmpty else { return .failure(AppError(.changeRefused, "\(what): pick at least one part")) }
        var chosen: Set<ConfigurationPart> = []
        for id in raw {
            guard let part = ConfigurationPart(rawValue: id) else {
                return .failure(AppError(.changeRefused, "\(what): unknown part “\(id.clean(40))”"))
            }
            chosen.insert(part)
        }
        return .success(chosen)
    }

    /// Nil when it's done, otherwise why not, and then nothing has changed.
    func change(_ c: Change, _ done: @escaping (AppError?) -> Void) {
        let name = c.name ?? ""
        switch c.what {                             // these go to the disk and back
        case "saveConfiguration": saved.save(as: name, done)
        case "loadConfiguration":
            guard !bridge.showLocked else { return done(AppError(.changeRefused, "Show Lock is on")) }
            switch parseParts(c.parts, for: c.what) {
            case .failure(let e): done(e)
            case .success(let parts): saved.load(name, parts: parts, done)
            }
        case "openConfiguration":
            guard !bridge.showLocked else { return done(AppError(.changeRefused, "Show Lock is on")) }
            switch parseParts(c.parts, for: c.what) {
            case .failure(let e): done(e)
            case .success(let parts): saved.open(Data((c.text ?? "").utf8), named: name, parts: parts, done)
            }
        case "removeConfiguration":
            guard !bridge.showLocked else { return done(AppError(.changeRefused, "Show Lock is on")) }
            guard saved.list.contains(where: { $0.name == name }) else { return done(AppError(.changeRefused, "there's no configuration called that")) }
            saved.remove(name, done)
        default: done(change(c))
        }
    }
    private func change(_ c: Change) -> AppError? {
        func no(_ why: String) -> AppError { AppError(.changeRefused, "\(c.what): \(why)") }
        switch c.what {                             // these don't depend on the kind of mixer
        case "showLock":
            guard let on = c.on else { return no("on or off") }
            bridge.showLocked = on
            return nil
        case "pmixEnabled":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let on = c.on else { return no("on or off") }
            bridge.personalMix.setEnabled(on)
            return nil
        case "pmixMaxDB":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let n = c.number else { return no("missing dB") }
            bridge.personalMix.setMaxLevelDB(Double(n))
            return nil
        case "pmixOption":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let k = c.text, let on = c.on else { return no("option name and on/off required") }
            bridge.personalMix.setOption(k, on)
            return nil
        case "pmixChannelMode":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let mode = c.text, PersonalMixConfig.validChannelModes.contains(mode) else { return no("auto, first32, first64 or all") }
            bridge.personalMix.setChannelMode(mode)
            return nil
        case "pmixEngineerPin":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            bridge.personalMix.setEngineerPin(c.text)
            return nil
        case "pmixAux":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let idx = c.number, (0..<32).contains(idx) else { return no("invalid aux") }
            if let on = c.on { bridge.personalMix.setAuxEnabled(idx, on) }
            if let name = c.name { bridge.personalMix.setAuxCustomName(idx, name) }
            if let pin = c.text { bridge.personalMix.setAuxPin(idx, pin) }
            return nil
        case "pauseMixer":
            guard let on = c.on else { return no("on or off") }
            if on, bridge.showLocked { return AppError(.changeRefused, "Show Lock is on") }
            bridge.mixerPaused = on
            return nil
        case "clearMonitor":
            bridge.activity.clear()
            return nil
        case "find": finder.search(); return nil
        case "reconnect": bridge.reconnect(); return nil
        case "resend": bridge.controller.repaintAll(); return nil
        case "extenderPort":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            let t = c.text ?? ""
            guard t.isEmpty || t == bridge.extenderPort || SurfaceMIDI.portNames().contains(t) else { return no("there's no port called that") }
            bridge.extenderPort = t.nonEmpty
            return nil
        case "surfaceModel":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let sm = c.text.flatMap(SurfaceModel.init(rawValue:)) else { return no("xtouch_ext or icon_p1m") }
            bridge.surfaceModel = sm
            return nil
        case "needsTouch":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let on = c.on else { return no("on or off") }
            bridge.needsTouch = on
            return nil
        case "mixer":
            guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
            guard let f = c.text.flatMap(MixerFormat.init(rawValue:)) else { return no("sq, sqrack, cq or dmix") }
            bridge.format = f
            return nil
        default: break
        }
        guard !bridge.showLocked else { return AppError(.changeRefused, "Show Lock is on") }
        let m = bridge.mixer
        guard c.mixer == m.rawValue else { return no("the page was showing another kind of mixer") }
        var l = bridge.layout
        switch c.what {
        case "address":
            let t = (c.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard Net.number(t) != nil else { return AppError(.badAddress, t.clean(60)) }
            if t != bridge.mixerAddress { bridge.mixerAddress = t } else if !bridge.controller.mixerOnline { bridge.reconnect() }
            return nil
        case "midiChannel":
            guard m.fixedMIDIChannel == nil, let n = c.number, (1...16).contains(n) else { return no("1 to 16, on an SQ") }
            bridge.midiChannel = n
            return nil
        case "faderLaw":
            guard let t = c.text, t == "automatic" || FaderLaw(rawValue: t) != nil else { return no("automatic, linear or audio") }
            bridge.faderLaw = FaderLaw(rawValue: t)
            return nil
        case "readsNames":
            guard let on = c.on else { return no("on or off") }
            if on != bridge.readsNames { bridge.readsNames = on }
            return nil
        case "showsMeters":
            guard let on = c.on else { return no("on or off") }
            bridge.showsMeters = on
            return nil
        case "softKeys":
            guard let on = c.on else { return no("on or off") }
            l.soloPressesSoftKeys = on
        case "keepLR":
            guard let keep = c.on else { return no("on or off") }
            // Layers nobody has changed are simply dealt out again; for others the page has asked.
            l = l.withKeepLROnStrip8(keep, for: m, rebank: bridge.hasStandardLayers || c.number == 1)
        case "follow":
            guard m == .sq, let on = c.on else { return no("on or off, on an SQ") }
            l.followsMixer = on
        case "steal":
            guard let s = bridge.controller.stealable else { return no("the mixer hasn't sent any layers") }
            bridge.controller.steal(s)
            return nil
        case "restore": l = l.restored(for: m)
        case "job":
            guard let g = c.text.flatMap(Gesture.init(key:)) else { return no("no such button") }
            guard let j = c.job.flatMap(StripJob.init(rawValue:)), m.jobs.contains(j) else { return no("not a job for the \(m.name)") }
            l.jobs[g.key] = j == m.standardJob(g) ? nil : j.rawValue
        case "standardJobs": l.jobs = [:]
        case "pageKnob", "pageName", "pageAdd", "pageRemove", "standardPages":      // `text` is whose, `number` which page
            guard let set = c.text.flatMap(PageSet.init(rawValue:)) else { return no("input or mix") }
            if c.what == "standardPages" { l.pages[set.rawValue] = nil; break }
            let all = l.channelPages(set, on: m)
            guard let n = c.number, all.indices.contains(n) else { return no("no such page") }
            switch c.what {
            case "pageKnob":
                guard let k = c.strip, (0..<ChannelPage.knobCount).contains(k) else { return no("no such knob") }
                guard let id = c.name, id.isEmpty || KnobItem.list(for: set, on: m).contains(where: { $0.id == id }) else { return no("the \(m.name) has no such setting there") }
                l.editPages(set, on: m) { $0[n].knobs[k] = id }
            case "pageName":
                guard let name = c.name else { return no("no name") }
                l.editPages(set, on: m) { $0[n].name = name }
            case "pageAdd":                             // after that one
                guard all.count < ChannelPage.most else { return no("that's the most there can be") }
                l.editPages(set, on: m) { $0.insert(.new, at: n + 1) }
            default:
                guard all.count > 1 else { return no("there must be one") }
                l.editPages(set, on: m) { $0.remove(at: n) }
            }
        case "layerName":
            guard !bridge.controller.followsMixer else { return no("these are the mixer's layers") }
            guard let i = c.layer, l.layers.indices.contains(i), let t = c.text else { return no("no such layer") }
            l.layers[i].name = t.clean(40)
        case "strip":
            guard let i = c.layer, bridge.controller.layers.indices.contains(i), let s = c.strip, (0..<MCU.strips).contains(s) else { return no("no such strip") }
            var on = bridge.controller.channel(layer: i, strip: s)
            if let id = c.channel {
                guard !bridge.controller.followsMixer else { return no("these are the mixer's layers") }
                guard id.isEmpty || m.channel(id) != nil else { return no("this mixer has no such channel") }
                guard !(l.keepLROnStrip8 && s == MCU.strips - 1) else { return no("strip 8 is kept for LR") }
                l.layers[i].strips[s] = id
                on = l.channel(layer: i, strip: s, on: m)
            }
            if let name = c.name.map({ $0.clean(40) }), let on {
                guard c.colour.map(Layout.colours.indices.contains) ?? true else { return no("no such colour") }
                l.labels[on.id] = name.isEmpty && c.colour == nil ? nil : .init(name: name, colour: c.colour)
            }
            if let id = c.bus {
                guard id.isEmpty || m.bus(id) != nil else { return no("this mixer has no such bus") }
                l.buses[s] = id
            }
        default: return no("not a setting")
        }
        bridge.layout = l
        return nil
    }

    // MARK: Over the network

    /// Names that can only be this computer's. Anything else could be a website
    /// that points its own name here to get a visitor's browser to change settings.
    static func isOurs(host: String) -> Bool {
        let h = host.split(separator: ":", omittingEmptySubsequences: false).first.map { $0.lowercased() } ?? ""
        guard !h.isEmpty else { return false }
        if Net.number(h) != nil || !h.contains(".") { return true }
        return [".local", ".lan", ".home", ".internal", ".localdomain", ".home.arpa"].contains { h.hasSuffix($0) }
    }

    /// Runs on the server's queue. Only looking at the settings and changing them happens on the main thread.
    func serve(on server: WebServer, log: @escaping () -> String) {
        let folder = saved.folder
        // Everyone who asks at about the same time gets the same answer, so any
        // number of pages costs the main thread one look every fifth of a second.
        var last: (when: TimeInterval, data: Data)?, waiting: [(WebServer.Response) -> Void] = []
        func look(refused: AppError? = nil, _ use: @escaping (Data) -> Void) {
            let state = state(refused: refused)
            server.later { if let d = try? JSONEncoder().encode(state) { use(d) } else { use(Data()) } }
        }
        func show(_ reply: @escaping (WebServer.Response) -> Void) {
            if let last, ProcessInfo.processInfo.systemUptime - last.when < 0.2 { return reply(.init(json: last.data)) }
            waiting.append(reply)
            guard waiting.count == 1 else { return }
            DispatchQueue.main.async {
                look { d in
                    last = (ProcessInfo.processInfo.systemUptime, d)
                    let all = waiting; waiting = []
                    for r in all { r(.init(json: d)) }
                }
            }
        }
        func showMonitor(advanced: Bool, _ reply: @escaping (WebServer.Response) -> Void) {
            DispatchQueue.main.async {
                let m = self.monitorState(advanced: advanced)
                server.later { reply(.init(json: (try? JSONEncoder().encode(m)) ?? Data())) }
            }
        }
        func make(_ c: Change, _ reply: @escaping (WebServer.Response) -> Void) {
            DispatchQueue.main.async { self.change(c) { refused in look(refused: refused) { last = nil; reply(.init(json: $0)) } } }
        }
        server.answer = { r, reply in
            let host = r.headers["host"] ?? ""
            guard Self.isOurs(host: host) else { return reply(.init(403, "Open this page with the Raspberry Pi's own name or address.")) }
            // Personal Mix routes (/mix*) stay accessible even when an Engineer PIN locks /.
            if self.bridge.personalMix.handle(r, reply: reply) { return }
            if r.method == "POST", r.path == "/auth" {
                return self.bridge.personalMix.handleEngineerAuth(r, reply: reply)
            }
            let isProtected = ["/state", "/change", "/monitor", "/monitor/all", "/log", "/configuration"].contains(r.path)
                || r.path.hasPrefix("/configurations/")
            if isProtected && !self.bridge.personalMix.checkEngineerAuth(r) {
                struct Locked: Encodable { let locked = true; let error: Problem }
                let body = (try? JSONEncoder().encode(Locked(error: Problem(AppError(.pinRequired, "enter Engineer PIN"))))) ?? Data("{\"locked\":true}".utf8)
                return reply(.init(json: body, status: 401))
            }
            switch (r.method, r.path) {
            case ("GET", "/"): reply(.init(file: WebPage.html, "text/html; charset=utf-8"))
            case ("GET", "/page.css"): reply(.init(file: WebPage.css, "text/css; charset=utf-8"))
            case ("GET", "/page.js"): reply(.init(file: WebPage.js, "text/javascript; charset=utf-8"))
            case ("GET", "/icon.svg"): reply(.init(file: WebPage.icon, "image/svg+xml"))
            case ("GET", "/state"): show(reply)
            case ("GET", "/monitor"): showMonitor(advanced: false, reply)
            case ("GET", "/monitor/all"): showMonitor(advanced: true, reply)
            case ("GET", "/log"): reply(.init(file: log(), "text/plain; charset=utf-8"))
            case ("GET", "/configuration"):
                DispatchQueue.main.async {
                    let cfg = self.bridge.configuration
                    let base = self.saved.current ?? "MixingSurface-\(self.bridge.mixer.rawValue.uppercased())"
                    server.later {
                        guard let d = try? cfg.data else { return reply(.init(404, "Not found")) }
                        reply(.init(json: d, attachment: base + ".json"))
                    }
                }
            case ("GET", let p) where p.hasPrefix("/configurations/"):
                // Only a name that could have been saved, so it can't lead out of the folder.
                guard let name = String(p.dropFirst(16)).removingPercentEncoding, Configuration.name(name) == name,
                      let d = try? Configurations.read(name, folder).data else { return reply(.init(404, "Not found")) }
                reply(.init(json: d, attachment: name + ".json"))
            case ("POST", "/change"):
                // A page from somewhere else can't send this type without asking first, and nobody answers.
                guard r.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else { return reply(.init(415, "JSON only")) }
                if let o = r.headers["origin"], o.lowercased() != "http://" + host.lowercased() { return reply(.init(403, "Not from that page")) }
                guard let c = try? JSONDecoder().decode(Change.self, from: Data(r.body)) else { return reply(.init(400, "Not a change")) }
                make(c, reply)
            case (_, "/change"), ("POST", _): reply(.init(405, "Not like that"))
            default: reply(.init(r.method == "GET" ? 404 : 405, r.method == "GET" ? "Not found" : "Not like that"))
            }
        }
    }
}

/// The newest lines of the log, for the page. The journal has the rest.
final class RecentLog {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        lines.append(s.hasSuffix("\n") ? s : s + "\n")
        if lines.count > 300 { lines.removeFirst(lines.count - 300) }
    }
    var text: String { lock.lock(); defer { lock.unlock() }; return lines.joined() }
}
