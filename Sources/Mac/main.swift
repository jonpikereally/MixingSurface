import AppKit

// MixingSurface: makes a Behringer X-Touch Extender control an Allen & Heath
// SQ or CQ mixer, over the mixer's documented MIDI-over-network protocol.
// The --commands it takes are in Core/Commands.swift.

Commands.run(CommandLine.arguments)

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let bridge = Bridge()
    private var item: NSStatusItem?
    private let statusMenu = NSMenu()
    private let appMenu = NSMenu(title: "MixingSurface")
    private let configureMenu = NSMenu(title: "Configure")
    private let settingsMenu = NSMenu(title: "Settings")
    private lazy var picker: MixerPicker = {
        let p = MixerPicker(bridge: bridge)
        p.onPick = { [weak self] in self?.settings?.refresh(); self?.virtualSurface?.refresh(); self?.refreshTitle() }
        return p
    }()
    private lazy var configurations: ConfigurationsMenu = {
        let c = ConfigurationsMenu(Configurations(bridge), bridge: bridge)
        c.beforeUse = { [weak self] in self?.settings?.window?.makeFirstResponder(nil) }      // keep what's being typed
        c.onUse = { [weak self] in self?.settings?.refresh(); self?.virtualSurface?.refresh(); self?.refreshTitle() }
        return c
    }()
    private var appliedPresence: AppPresence?
    private var appliedPolicy: NSApplication.ActivationPolicy?
    private var monitorOpen = false
    private var settings: SettingsWindow?
    private var virtualSurface: VirtualSurfaceWindow?
    private var monitor: LiveMonitorWindow?
    private var personalMixWindow: PersonalMixWindow?
    private let mixServer = WebServer()
    private var mixServerRunning = false
    private var mixServerPort: UInt16 = PersonalMixConfig.defaultPort
    private var checking = false
    private var noNap: NSObjectProtocol?

    func applicationDidFinishLaunching(_ note: Notification) {
        // Two copies would fight over the mixer's one MIDI connection.
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
            NSApp.terminate(nil); return
        }
        // A napped app's timers can fire seconds late, which would freeze the faders.
        noNap = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                      reason: "Connecting the X-Touch Extender to the mixer")
        statusMenu.delegate = self
        applyPresence(launching: true)
        bridge.onChange = { [weak self] in
            self?.applyPresence()
            self?.refreshTitle()
            self?.virtualSurface?.refresh()
            self?.monitor?.refreshStatus()
            if let s = self?.settings, s.window?.isVisible == true { s.refreshExtender(); s.refreshLock() }
        }
        bridge.activity.onEvent = { [weak self] in self?.monitor?.record($0) }
        bridge.activity.onClear = { [weak self] in self?.monitor?.cleared() }
        bridge.onSurfacePaint = { [weak self] views in self?.virtualSurface?.refresh(views) }
        bridge.onMeterStep = { [weak self] strip, step in self?.virtualSurface?.meterStep(strip: strip, step: step) }
        bridge.aroundLayersMove = { [weak self] move in if let s = self?.settings { s.layersMove(move) } else { move() } }
        bridge.personalMix.onConfigChange = { [weak self] in self?.syncPersonalMixServer() }
        mixServer.answer = { [weak self] r, reply in
            guard let self else { return reply(.init(503, "Stopping")) }
            let host = r.headers["host"] ?? ""
            let h = host.split(separator: ":", omittingEmptySubsequences: false).first.map { $0.lowercased() } ?? ""
            let allowed = !h.isEmpty && (Net.number(h) != nil || !h.contains(".") || [".local", ".lan", ".home", ".internal", ".localdomain", ".home.arpa"].contains { h.hasSuffix($0) })
            guard allowed else { return reply(.init(403, "Open this page with this Mac's own name or address.")) }
            if self.bridge.personalMix.handle(r, reply: reply) { return }
            if r.method == "GET", r.path == "/" {
                return reply(.init(bytes: [], type: "text/plain; charset=utf-8", status: 302, extraHeaders: [("Location", "/mix")]))
            }
            reply(.init(404, "Not found"))
        }
        bridge.start()
        syncPersonalMixServer()
        configurations.refresh()
        Updater.shared.onChange = { [weak self] in self?.refreshTitle() }
        Updater.shared.startAutomaticChecks()
        reportFailedUpdateIfAny()
        refreshTitle()
        if bridge.opensVirtualSurface { outsideMainQueue { self.openVirtualSurface() } }
        if bridge.mixerAddress.isEmpty { outsideMainQueue { self.openSettings() } }
    }

    func applicationWillTerminate(_ note: Notification) {
        mixServer.stop()
        virtualSurface?.releaseAll()
        bridge.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if bridge.mixerAddress.isEmpty { openSettings() } else { openVirtualSurface() }
        }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let c = bridge.controller
        let status = NSMenuItem(title: bridge.mixerPaused ? "\(bridge.mixer.name): paused"
                                : c.mixerOnline ? "\(bridge.mixer.name): connected at \(bridge.mixerAddress)"
                                : bridge.mixerAddress.isEmpty ? "\(bridge.mixer.name): no address set" : "\(bridge.mixer.name): not connected",
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        let surface = NSMenuItem(title: VirtualSurfaceWindow.name, action: #selector(openVirtualSurface), keyEquivalent: "")
        surface.target = self; surface.state = bridge.virtualSurfaceOpen ? .on : .off
        menu.addItem(surface)
        let mon = NSMenuItem(title: LiveMonitorWindow.name, action: #selector(openMonitor), keyEquivalent: "")
        mon.target = self; mon.state = monitorOpen ? .on : .off
        menu.addItem(mon)
        let pmix = NSMenuItem(title: "Personal Mix (Phones)…", action: #selector(openPersonalMix), keyEquivalent: "")
        pmix.target = self
        menu.addItem(pmix)
        let prefs = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)
        let reconn = NSMenuItem(title: "Reconnect", action: #selector(reconnect), keyEquivalent: "")
        reconn.target = self
        menu.addItem(reconn)
        let pause = NSMenuItem(title: bridge.mixerPaused ? Bridge.resumeTitle : Bridge.pauseTitle, action: #selector(togglePauseMixer), keyEquivalent: "")
        pause.target = self; pause.isEnabled = bridge.mixerPaused || !bridge.showLocked
        menu.addItem(pause)
        let lock = NSMenuItem(title: Bridge.showLockTitle, action: #selector(toggleShowLock), keyEquivalent: "")
        lock.target = self; lock.state = bridge.showLocked ? .on : .off
        menu.addItem(lock)
        return menu
    }

    private func applyPresence(launching: Bool = false) {
        let p = bridge.appPresence
        let wantDock = p.showsInDock || monitorOpen
        let policy: NSApplication.ActivationPolicy = wantDock ? .regular : .accessory
        let presenceChanged = launching || p != appliedPresence
        let policyChanged = launching || policy != appliedPolicy
        guard presenceChanged || policyChanged else { return }
        appliedPresence = p
        appliedPolicy = policy
        if presenceChanged {
            if p.showsInMenuBar {
                if item == nil {
                    let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                    i.menu = statusMenu
                    item = i
                }
                refreshTitle()
            } else if let i = item {
                NSStatusBar.system.removeStatusItem(i)
                item = nil
            }
        }
        let hadWindow = (settings?.window?.isVisible == true) || (virtualSurface?.window?.isVisible == true) || monitorOpen
        if launching || NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        guard !launching else { return }
        if presenceChanged, p == .dock, !hadWindow {
            if bridge.mixerAddress.isEmpty { openSettings() } else { openVirtualSurface() }
        } else if hadWindow {
            DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
        }
    }

    func buildMainMenu() -> NSMenu {
        let main = NSMenu()
        appMenu.delegate = self
        let appHolder = NSMenuItem(); appHolder.submenu = appMenu; main.addItem(appHolder)

        configureMenu.delegate = self
        let configureHolder = NSMenuItem(); configureHolder.submenu = configureMenu; main.addItem(configureHolder)

        settingsMenu.delegate = self
        let settingsHolder = NSMenuItem(); settingsHolder.submenu = settingsMenu; main.addItem(settingsHolder)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editHolder = NSMenuItem(); editHolder.submenu = edit; main.addItem(editHolder)

        let win = NSMenu(title: "Window")
        let surfItem = NSMenuItem(title: VirtualSurfaceWindow.name, action: #selector(openVirtualSurface), keyEquivalent: "1")
        surfItem.target = self; win.addItem(surfItem)
        let monItem = NSMenuItem(title: LiveMonitorWindow.name, action: #selector(openMonitor), keyEquivalent: "2")
        monItem.target = self; win.addItem(monItem)
        let pmixItem = NSMenuItem(title: "Personal Mix (Phones)…", action: #selector(openPersonalMix), keyEquivalent: "3")
        pmixItem.target = self; win.addItem(pmixItem)
        let setItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        setItem.target = self; win.addItem(setItem)
        win.addItem(.separator())
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let winHolder = NSMenuItem(); winHolder.submenu = win; main.addItem(winHolder)
        NSApp.windowsMenu = win
        menuNeedsUpdate(appMenu)
        menuNeedsUpdate(settingsMenu)
        return main
    }

    private func refreshTitle() {
        let ok = bridge.controller.mixerOnline && bridge.controller.surfaceOnline && bridge.problems.isEmpty
        let mark = !bridge.problems.isEmpty ? "⚠︎" : bridge.mixerPaused ? "⏸" : ok ? "●" : "○"
        let lock = bridge.showLocked ? " 🔒" : ""
        let title = "\(bridge.mixer.name) \(mark)\(lock)" + (Updater.shared.available != nil ? " ⬆︎" : "")
        guard let b = item?.button, b.title != title else { return }
        b.title = title
        b.toolTip = bridge.problems.isEmpty ? "MixingSurface" : ErrorReporter.hover
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu !== appMenu, menu !== settingsMenu { configurations.refresh() }        // ready by the time its own menu opens
        func info(_ t: String) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        @discardableResult
        func add(_ t: String, _ a: Selector?, to m: NSMenu? = nil, tag: Int = 0, on: Bool = false, tip: String? = nil, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: key)
            i.target = self; i.tag = tag; i.state = on ? .on : .off; i.toolTip = tip
            (m ?? menu).addItem(i)
            return i
        }
        func presenceSubmenu() -> NSMenu {
            let sub = NSMenu()
            for p in AppPresence.allCases { add(p.title, #selector(pickPresence(_:)), to: sub, on: p == bridge.appPresence).representedObject = p.rawValue }
            return sub
        }
        /// The quick settings: in the menu bar's Settings menu, and a section of the menu bar item's menu.
        func addQuickSettings() {
            add(Bridge.opensSurfaceTitle, #selector(toggleOpensSurface), on: bridge.opensVirtualSurface, tip: Bridge.opensSurfaceNote)
            add("Show App In", nil).submenu = presenceSubmenu()
        }
        if menu === settingsMenu {
            add("All Settings…", #selector(openSettings))       // ⌘, is the app menu's Settings… already
            menu.addItem(.separator())
            addQuickSettings()
            return
        }
        func addMixerSection() {
            let c = bridge.controller, locked = bridge.showLocked
            info(bridge.mixerPaused ? "\(bridge.mixer.name): paused" + (bridge.mixerAddress.isEmpty ? "" : " (\(bridge.mixerAddress))")
                 : c.mixerOnline ? "\(bridge.mixer.name): connected at \(bridge.mixerAddress)"
                 : bridge.mixerAddress.isEmpty ? "\(bridge.mixer.name): no address set" : "\(bridge.mixer.name): not connected (\(bridge.mixerAddress))")
            if c.mixerOnline {
                let scene = c.currentScene.map { " · Scene \($0)" } ?? ""
                if bridge.mixer == .dmix {
                    info("    VSKP (TCP 1703)\(scene)")
                } else {
                    info("    \(c.law == .linear ? "Linear" : "Audio") taper\(bridge.faderLaw == nil ? " (automatic)" : "") · MIDI channel \(bridge.midiChannel)\(scene)")
                }
            }
            let ext: String
            switch (bridge.extenderName, bridge.virtualSurfaceOpen) {
            case (let p?, true): ext = "\(p) + Virtual Surface"
            case (let p?, false): ext = p
            case (nil, true): ext = "Virtual Surface"
            case (nil, false): ext = "not connected"
            }
            info("\(bridge.surfaceModel.shortTitle): \(ext)")
            if locked { info("🔒 Show Lock is on — setup changes are locked") }
            if let last = bridge.activity.latestSimple {
                let text = last.text.count > 48 ? String(last.text.prefix(47)) + "…" : last.text
                info("Last: \(last.time) \(text)")
            }
            if !bridge.problems.isEmpty {
                menu.addItem(.separator())
                for e in bridge.problems.values.sorted(by: { $0.code.rawValue < $1.code.rawValue }) {
                    let i = add("⚠️ Problem \(e.code.rawValue) — click for details", #selector(showProblem(_:)), tip: "\(e.code.summary)\n\(ErrorReporter.hover)")
                    i.representedObject = e.code.rawValue
                }
            }
            menu.addItem(.separator())
            let formats = NSMenu(), layers = NSMenu(), sends = NSMenu(), ports = NSMenu()
            for mk in MixerMake.allCases {
                let sub = NSMenu()
                for f in mk.formats { add(f.title, #selector(pickFormat(_:)), to: sub, on: f == bridge.format).representedObject = f.rawValue }
                add(mk.title, nil, to: formats, on: mk == bridge.format.make).submenu = sub
            }
            if c.followsMixer {
                // The SQ's layers once each, then the parts of the one in use, by the SQ's own fader numbers.
                let now = c.layerHead(c.layer)
                for n in c.layers.indices where n == 0 || c.layerHead(n) != c.layerHead(n - 1) {
                    let empty = c.layers[n].strips.allSatisfy(\.isEmpty)
                    add("Layer \(c.layerHead(n))\(empty ? " (empty)" : "")", #selector(pickLayer(_:)), to: layers, tag: n, on: c.layerHead(n) == now)
                }
                let parts = c.layers.indices.filter { c.layerHead($0) == now }
                if parts.count > 1 {
                    layers.addItem(.separator())
                    for n in parts { add(c.layers[n].name.prefix(1).uppercased() + c.layers[n].name.dropFirst(), #selector(pickLayer(_:)), to: layers, tag: n, on: n == c.layer) }
                }
            } else {
                for n in c.layers.indices { add(c.layerTitle(n), #selector(pickLayer(_:)), to: layers, tag: n, on: n == c.layer) }
            }
            layers.addItem(.separator())
            if c.model == .sq {
                add(Layout.followTitle, locked ? nil : #selector(toggleFollow), to: layers, on: c.layout.followsMixer, tip: locked ? "Unlock Show Lock to change this." : Layout.followNote)
                add(Layout.stealTitle, (locked || c.stealable == nil) ? nil : #selector(stealLayers), to: layers, tip: locked ? "Unlock Show Lock to steal layers." : Layout.stealNote)
            }
            add("Edit Layers…", #selector(editLayers), to: layers, tip: "Names, and what each strip controls on each layer")
            add("Main Mix (LR)", #selector(pickBus(_:)), to: sends, tag: -1, on: c.bus == nil && c.spilled == nil)
            for n in 0..<MCU.strips { if let b = c.layout.bus(n, on: c.model) { add("Sends to \(c.name(b.master))", #selector(pickBus(_:)), to: sends, tag: n, on: c.bus == b) } }
            if let s = c.spilled {
                add("\(c.name(s))'s Sends Spilled", #selector(pickBus(_:)), to: sends, tag: -1, on: true, tip: "Back to the main mix")
            } else if c.model.selects {
                add(c.selected.map { "Spill \(c.name($0))'s Sends" } ?? "Spill the Selected Channel's Sends", c.selected == nil ? nil : #selector(spillSelected), to: sends,
                    tip: "Its send to each strip's sends bus, on the faders")
            }
            sends.addItem(.separator())
            add("Edit Faders Control…", #selector(editSends), to: sends, tip: "Which bus each strip's sends go to")
            add("Find Automatically", #selector(pickPort(_:)), to: ports, on: !bridge.extenderOnNetwork && bridge.extenderPort == nil)
            if bridge.surfaceModel.supportsNetwork {
                add("Network\(bridge.extenderAddress.nonEmpty.map { " (\($0))" } ?? "…")", #selector(pickNetwork), to: ports, on: bridge.extenderOnNetwork, tip: "An Extender on the network, at the address in Settings")
            }
            ports.addItem(.separator())
            for p in SurfaceMIDI.portNames() { add(p, #selector(pickPort(_:)), to: ports, on: !bridge.extenderOnNetwork && bridge.extenderPort == p).representedObject = p }
            let surfaces = NSMenu()
            for sm in SurfaceModel.allCases { add(sm.title, #selector(pickSurface(_:)), to: surfaces, on: sm == bridge.surfaceModel).representedObject = sm.rawValue }
            // No tooltips on these: one would cover the top of the menu it opens.
            add("Configurations", nil).submenu = configurations.menu()
            let formatItem = add("Format", nil); formatItem.submenu = formats; formatItem.isEnabled = !locked
            let mixerItem = add("Mixer", nil); mixerItem.submenu = picker.menu(); mixerItem.isEnabled = !locked
            let surfaceItem = add("Control Surface", nil); surfaceItem.submenu = surfaces; surfaceItem.isEnabled = !locked
            let portItem = add("MIDI Port", nil); portItem.submenu = ports; portItem.isEnabled = !locked
            /// Which press does it, as Settings has it now.
            func by(_ j: StripJob) -> String { c.layout.gesture(doing: j, on: c.model).map { " (\($0.menuTitle))" } ?? "" }
            add("Layer" + by(.layer), nil).submenu = layers
            add("Faders Control" + by(.sends), nil).submenu = sends
            add(VirtualSurfaceWindow.name, #selector(openVirtualSurface), on: bridge.virtualSurfaceOpen)
            add("\(LiveMonitorWindow.name)…", #selector(openMonitor), on: monitorOpen, tip: "Watch decoded MIDI, Extender and mixer messages live")
            add("Personal Mix (Phones)…", #selector(openPersonalMix), on: bridge.personalMix.config.enabled, tip: "SQ4U-style personal monitor mixes for band phones (dMix 128)")
            menu.addItem(.separator())
            add(bridge.mixerPaused ? Bridge.resumeTitle : Bridge.pauseTitle,
                (!bridge.mixerPaused && locked) ? nil : #selector(togglePauseMixer),
                tip: (!bridge.mixerPaused && locked) ? "Show Lock is on — unlock Show Lock to pause the mixer link." : Bridge.pauseNote)
            add(Bridge.showLockTitle, #selector(toggleShowLock), on: locked, tip: Bridge.showLockNote)
            add("Reconnect", #selector(reconnect), tip: "Reopen the connections to the mixer and the Extender. No levels are sent to the mixer.")
            add("Resend Everything to the Extender", #selector(resend), tip: "Redraw the displays and lights, and put the motors back on the mixer's levels.")
        }

        if menu === appMenu {
            info("MixingSurface \(AppVersion.version) (built \(AppVersion.built))")
            add(checking ? "Checking for Updates…" : Updater.shared.available.map { "⬆︎ Install Update to v\($0.version)…" } ?? "Check for Updates…",
                checking ? nil : #selector(checkForUpdates))
            add("Update Source…", #selector(editUpdateSource))
            menu.addItem(.separator())
            add("Settings…", #selector(openSettings), key: ",")
            add("Show App In", nil).submenu = presenceSubmenu()
            menu.addItem(.separator())
            add("Show Log", #selector(showLog))
            add("MixingSurface on GitHub", #selector(openGitHub))
            menu.addItem(.separator())
            menu.addItem(withTitle: "Hide MixingSurface", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            menu.addItem(withTitle: "Quit MixingSurface", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            return
        }

        addMixerSection()
        if menu === statusMenu {
            menu.addItem(.separator())
            add("Settings…", #selector(openSettings), key: ",")
            addQuickSettings()
            menu.addItem(.separator())
            add(checking ? "Checking for Updates…" : Updater.shared.available.map { "⬆︎ Install Update to v\($0.version)…" } ?? "Check for Updates…",
                checking ? nil : #selector(checkForUpdates))
            add("Update Source…", #selector(editUpdateSource))
            add("Show Log", #selector(showLog))
            add("MixingSurface on GitHub", #selector(openGitHub))
            info("MixingSurface \(AppVersion.version) (built \(AppVersion.built))")
            menu.addItem(withTitle: "Quit MixingSurface", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
    }

    @objc private func showProblem(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let code = ErrorCode(rawValue: raw), let e = bridge.problems[code] else { return }
        ErrorReporter.show(e)
    }
    @objc private func pickFormat(_ s: NSMenuItem) {
        guard !bridge.showLocked, let f = (s.representedObject as? String).flatMap(MixerFormat.init(rawValue:)), f != bridge.format else { return }
        settings?.window?.makeFirstResponder(nil)       // save what's being typed to the mixer it was typed for
        bridge.format = f
        settings?.refresh()
        virtualSurface?.refresh()
        refreshTitle()
        if bridge.mixerAddress.isEmpty { openSettings() }
    }
    @objc private func pickLayer(_ s: NSMenuItem) { bridge.controller.show(layer: s.tag) }
    @objc private func toggleFollow() {
        guard !bridge.showLocked else { return }
        let turn = { self.bridge.layout.followsMixer.toggle() }
        if let s = settings { s.layersMove(turn) } else { turn() }
    }
    @objc private func stealLayers() {
        guard !bridge.showLocked else { return }
        SettingsWindow.askToSteal(bridge)
    }
    @objc private func pickBus(_ s: NSMenuItem) { bridge.controller.show(bus: bridge.controller.layout.bus(s.tag, on: bridge.controller.model)) }
    @objc private func spillSelected() { if let c = bridge.controller.selected { bridge.controller.show(spill: c) } }
    @objc private func pickSurface(_ s: NSMenuItem) {
        guard !bridge.showLocked, let raw = s.representedObject as? String, let sm = SurfaceModel(rawValue: raw) else { return }
        bridge.surfaceModel = sm
        settings?.refreshExtender()
        refreshTitle()
    }
    @objc private func pickPort(_ s: NSMenuItem) {
        guard !bridge.showLocked else { return }
        bridge.extenderPort = s.representedObject as? String
        bridge.extenderOnNetwork = false
        settings?.refreshExtender()
    }
    /// Straight to the Extender on the network, or to Settings for its address.
    @objc private func pickNetwork() {
        guard !bridge.showLocked else { return }
        bridge.extenderOnNetwork = true
        if bridge.extenderAddress.isEmpty { openSettings(); settings?.askExtenderAddress() } else { settings?.refreshExtender() }
    }
    @objc private func togglePauseMixer() {
        if !bridge.mixerPaused, bridge.showLocked { return }
        bridge.mixerPaused.toggle()
        refreshTitle()
    }
    @objc private func toggleShowLock() {
        bridge.showLocked.toggle()
        settings?.refreshLock()
        refreshTitle()
    }
    @objc private func pickPresence(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let p = AppPresence(rawValue: raw) else { return }
        bridge.appPresence = p
        settings?.refresh()
    }
    @objc private func toggleOpensSurface() {
        bridge.opensVirtualSurface.toggle()
        settings?.refresh()
    }
    @objc private func reconnect() { bridge.reconnect() }
    @objc private func resend() { bridge.controller.repaintAll() }
    @objc func openVirtualSurface() {
        if virtualSurface == nil {
            virtualSurface = VirtualSurfaceWindow(bridge: bridge, onOpenSettings: { [weak self] in self?.openSettings() },
                                                  onOpenMonitor: { [weak self] in self?.openMonitor() })
            virtualSurface?.window?.center()
        }
        virtualSurface?.open()
        refreshTitle()
    }
    @objc func openMonitor() {
        if monitor == nil {
            monitor = LiveMonitorWindow(bridge: bridge) { [weak self] open in
                guard let self else { return }
                self.monitorOpen = open
                self.applyPresence()
            }
            monitor?.window?.center()
        }
        monitor?.open()
    }
    @objc func openPersonalMix() {
        if personalMixWindow == nil {
            personalMixWindow = PersonalMixWindow(
                bridge: bridge,
                getPort: { [weak self] in self?.mixServerPort ?? PersonalMixConfig.defaultPort },
                onServerToggle: { [weak self] in self?.syncPersonalMixServer() }
            )
            personalMixWindow?.window?.center()
        }
        personalMixWindow?.open()
    }
    private func syncPersonalMixServer() {
        let want = bridge.personalMix.config.enabled
        if !want {
            if mixServerRunning {
                mixServer.stop()
                mixServerRunning = false
                bridge.clear(.pageNotStarted)
            }
            return
        }
        if mixServerRunning { return }
        let env = ProcessInfo.processInfo.environment["MS_MIX_WEB"]?.split(separator: ":").map(String.init) ?? []
        let addr: UInt32 = env.count == 2 ? (Net.number(env[0]) ?? 0) : 0
        let basePort: UInt16 = env.count == 2 ? (UInt16(env[1]) ?? PersonalMixConfig.defaultPort) : bridge.personalMix.config.port
        var errs: [String] = []
        for p in basePort..<(basePort + 10) {
            do {
                try mixServer.start(address: addr, port: p)
                mixServerPort = p
                mixServerRunning = true
                bridge.clear(.pageNotStarted)
                ErrorReporter.note("Personal Mix server listening on port \(p)")
                return
            } catch {
                errs.append("port \(p): \(error.localizedDescription)")
            }
        }
        bridge.report(AppError(.pageNotStarted, errs.joined(separator: ", ")))
    }
    @objc private func editLayers() { openSettings(); settings?.showLayers() }
    @objc private func editSends() { openSettings(); settings?.showSends() }
    @objc func openSettings() {
        if settings == nil { settings = SettingsWindow(bridge: bridge, picker: picker, configurations: configurations); settings?.window?.center() }
        settings?.window?.makeFirstResponder(nil)           // save a name that's being typed
        settings?.refresh()
        NSApp.activate(ignoringOtherApps: true)
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Updates (same behaviour as PasteStack and Curtain)

    @objc private func checkForUpdates() {
        if let m = Updater.shared.available { offerInstall(m); return }
        checking = true
        Updater.shared.check { [weak self] result in
            guard let self else { return }
            self.checking = false
            self.refreshTitle()
            outsideMainQueue { self.showCheckResult(result) }
        }
    }

    private func showCheckResult(_ result: Result<UpdateManifest?, Error>) {
        switch result {
        case .success(let m?):
            offerInstall(m)
        case .success(nil):
            let alert = NSAlert()
            alert.messageText = "MixingSurface is up to date"
            alert.informativeText = "You're running v\(AppVersion.version), the newest version available."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        case .failure(let error):
            showUpdateError(error)
        }
    }

    private func offerInstall(_ m: UpdateManifest) {
        let alert = NSAlert()
        alert.messageText = "Update to MixingSurface v\(m.version)?"
        var text = "You have v\(AppVersion.version)."
        if let notes = m.notes, !notes.isEmpty { text += "\n\nWhat's new:\n\(notes)" }
        text += "\n\nMixingSurface will quit, update itself and reopen. Your settings are kept, "
            + "and the faders are idle for a few seconds. macOS may ask again to allow the local network. Don't update during a show."
        if Bundle.main.bundleURL.path.contains("/AppTranslocation/") {
            text += "\n\nThis copy was opened straight from a download, so the update will be installed in "
                + "~/Applications. Delete the downloaded copy afterwards."
        }
        alert.informativeText = text
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        checking = true
        Updater.shared.install(m) { [weak self] error in
            self?.checking = false
            outsideMainQueue { self?.showUpdateError(error) }
        }
    }

    private func showUpdateError(_ error: Error) {
        let e = AppError(wrapping: error)
        ErrorReporter.log(e)
        let sourceProblem = e.code == .noUpdateSource || e.code == .badUpdateSource
        let picked = ErrorReporter.present(e, title: "Couldn't update MixingSurface",
                                           actions: sourceProblem ? ["Set Update Source…"] : [])
        if picked == 0 { editUpdateSource() }
    }

    /// The swap script leaves a coded marker when installing an update fails
    /// and it has put the previous version back.
    private func reportFailedUpdateIfAny() {
        let marker = Updater.swapFailureMarker
        guard let text = try? String(contentsOf: marker, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: marker)
        let parts = text.split(separator: "|", maxSplits: 1).map(String.init)
        let code = parts.first.flatMap { ErrorCode(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? .updateSwapFailed
        let e = AppError(code, parts.count > 1 ? parts[1] : "")
        ErrorReporter.log(e)
        outsideMainQueue { ErrorReporter.present(e, title: "Couldn't install the update") }
    }

    @objc private func editUpdateSource() {
        let alert = NSAlert()
        alert.messageText = "Update Source"
        alert.informativeText = "Where MixingSurface looks for new versions: a web link or a file path to a latest.json feed. "
            + "Leave it empty to use the built-in source"
            + (AppVersion.updateFeed.isEmpty ? " (none in this build)." : ":\n\(AppVersion.updateFeed)")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.stringValue = UserDefaults.standard.string(forKey: "updateFeed") ?? ""
        field.placeholderString = AppVersion.updateFeed.isEmpty ? "https://…/latest.json" : AppVersion.updateFeed
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty && Updater.url(from: value) == nil {
            showUpdateError(AppError(.badUpdateSource, value))
            return
        }
        Updater.shared.feed = value
        Updater.shared.check { _ in }
    }

    @objc private func showLog() {
        let url = ErrorReporter.logURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let alert = NSAlert()
            alert.messageText = "Nothing logged yet"
            alert.informativeText = "The log appears at ~/Library/Logs/MixingSurface.log after the first problem."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func openGitHub() {
        if let url = URL(string: "https://github.com/jonpikereally/MixingSurface") { NSWorkspace.shared.open(url) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.mainMenu = delegate.buildMainMenu()
app.setActivationPolicy(delegate.bridge.appPresence.showsInDock ? .regular : .accessory)
app.run()
