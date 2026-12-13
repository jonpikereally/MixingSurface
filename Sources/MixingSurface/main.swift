import AppKit

// MixingSurface: makes a Behringer X-Touch Extender control an Allen & Heath
// SQ or CQ mixer, over the mixer's documented MIDI-over-network protocol.
//
//   MixingSurface --print-error-list   every error code, as ERRORS.md rows
//   MixingSurface --ports              MIDI ports, and which one looks like the Extender
//   MixingSurface --sq-probe <address>  check the mixer's own protocol; reads only (--cq-probe for a CQ)
//   MixingSurface --sq-solo-test <address> <channel id>  switches one solo on and off again (--cq-solo-test for a CQ)
//   MixingSurface --sq-control-test <address> <channel id> <control>...  moves each setting and puts it back (--cq-control-test for a CQ)
//   MixingSurface --sq-watch <address> [minutes]  prints what others change on the SQ; only listens
//   MixingSurface --monitor            print what the Extender sends (Ctrl-C to stop)

let arguments = CommandLine.arguments
if arguments.contains("--print-error-list") {
    for c in ErrorCode.allCases { print("| \(c.rawValue) | \(c.summary) | \(c.hint) |") }
    exit(0)
}
if arguments.contains("--ports") {
    let names = SurfaceMIDI.portNames(), pick = SurfaceMIDI.pick(names)
    print(names.isEmpty ? "No MIDI ports." : names.map { $0 == pick ? "\($0)   <- would use this one" : $0 }.joined(separator: "\n"))
    exit(0)
}
if arguments.contains("--monitor") { Monitor.run() }
if let i = arguments.firstIndex(of: "--sq-solo-test") { SoloTest.run(.sq, Array(arguments.dropFirst(i + 1))) }
if let i = arguments.firstIndex(of: "--cq-solo-test") { SoloTest.run(.cq, Array(arguments.dropFirst(i + 1))) }
if let i = arguments.firstIndex(of: "--sq-watch") { Watch.run(Array(arguments.dropFirst(i + 1))) }
if let i = arguments.firstIndex(of: "--sq-control-test") { ControlTest.run(.sq, Array(arguments.dropFirst(i + 1))) }
if let i = arguments.firstIndex(of: "--cq-control-test") { ControlTest.run(.cq, Array(arguments.dropFirst(i + 1))) }
if let i = arguments.firstIndex(of: "--sq-probe") { Probe.run(.sq, Array(arguments.dropFirst(i + 1))) }
if let i = arguments.firstIndex(of: "--cq-probe") { Probe.run(.cq, Array(arguments.dropFirst(i + 1))) }

enum Monitor {
    static func run() -> Never {
        let s = SurfaceMIDI()
        var parser = MIDIParser()
        s.onConnectionChange = { print(s.portName.map { "Listening to \($0)" } ?? "Extender not connected") }
        s.onBytes = { b in
            parser.feed(b) { m in
                let h = m.map { String(format: "%02X", $0) }.joined(separator: " ")
                print(h, MCU.decode(m).map { "  \($0)" } ?? "  (not used)")
            }
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        do { try s.start() } catch { print(error.localizedDescription); exit(1) }
        if !s.isConnected { print("No X-Touch found. Ports: \(SurfaceMIDI.portNames())") }
        RunLoop.main.run()
        exit(0)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let bridge = Bridge()
    private var item: NSStatusItem?
    private var settings: SettingsWindow?
    private var virtualSurface: VirtualSurfaceWindow?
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
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        i.menu = menu
        item = i
        bridge.onChange = { [weak self] in
            self?.refreshTitle()
            self?.virtualSurface?.refresh()
        }
        bridge.onSurfacePaint = { [weak self] views in self?.virtualSurface?.refresh(views) }
        bridge.onMeterStep = { [weak self] strip, step in self?.virtualSurface?.meterStep(strip: strip, step: step) }
        bridge.start()
        Updater.shared.onChange = { [weak self] in self?.refreshTitle() }
        Updater.shared.startAutomaticChecks()
        reportFailedUpdateIfAny()
        refreshTitle()
        if bridge.mixerAddress.isEmpty { outsideMainQueue { self.openSettings() } }
    }

    func applicationWillTerminate(_ note: Notification) {
        virtualSurface?.releaseAll()
        bridge.stop()
    }

    private func refreshTitle() {
        let ok = bridge.controller.mixerOnline && bridge.controller.surfaceOnline && bridge.problems.isEmpty
        let title = "\(bridge.mixer.name) \(ok ? "●" : bridge.problems.isEmpty ? "○" : "⚠︎")" + (Updater.shared.available != nil ? " ⬆︎" : "")
        guard let b = item?.button, b.title != title else { return }
        b.title = title
        b.toolTip = bridge.problems.isEmpty ? "MixingSurface" : ErrorReporter.hover
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = bridge.controller
        func info(_ t: String) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        @discardableResult
        func add(_ t: String, _ a: Selector?, to m: NSMenu? = nil, tag: Int = 0, on: Bool = false, tip: String? = nil, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: key)
            i.target = self; i.tag = tag; i.state = on ? .on : .off; i.toolTip = tip
            (m ?? menu).addItem(i)
            return i
        }
        info(c.mixerOnline ? "\(bridge.mixer.name): connected at \(bridge.mixerAddress)"
             : bridge.mixerAddress.isEmpty ? "\(bridge.mixer.name): no address set" : "\(bridge.mixer.name): not connected (\(bridge.mixerAddress))")
        if c.mixerOnline { info("    \(c.law == .linear ? "Linear" : "Audio") taper\(bridge.faderLaw == nil ? " (automatic)" : "") · MIDI channel \(bridge.midiChannel)") }
        let ext: String
        switch (bridge.surface.portName, bridge.virtualSurfaceOpen) {
        case (let p?, true): ext = "\(p) + Virtual Surface"
        case (let p?, false): ext = p
        case (nil, true): ext = "Virtual Surface"
        case (nil, false): ext = "not connected"
        }
        info("Extender: \(ext)")
        if !bridge.problems.isEmpty {
            menu.addItem(.separator())
            for e in bridge.problems.values.sorted(by: { $0.code.rawValue < $1.code.rawValue }) {
                let i = add("⚠️ Problem \(e.code.rawValue) — click for details", #selector(showProblem(_:)), tip: "\(e.code.summary)\n\(ErrorReporter.hover)")
                i.representedObject = e.code.rawValue
            }
        }
        menu.addItem(.separator())
        let mixers = NSMenu(), layers = NSMenu(), sends = NSMenu(), ports = NSMenu()
        for m in MixerModel.allCases { add(m.models, #selector(pickMixer(_:)), to: mixers, on: m == bridge.mixer).representedObject = m.rawValue }
        for (n, l) in c.layout.layers.enumerated() { add("\(n + 1): \(l.name)", #selector(pickLayer(_:)), to: layers, tag: n, on: n == c.layer) }
        add("Main Mix (LR)", #selector(pickBus(_:)), to: sends, tag: -1, on: c.bus == nil)
        for n in 0..<MCU.strips { if let b = c.layout.bus(n, on: c.model) { add("Sends to \(c.name(b.master))", #selector(pickBus(_:)), to: sends, tag: n, on: c.bus == b) } }
        add("Find Automatically", #selector(pickPort(_:)), to: ports, on: bridge.extenderPort == nil)
        ports.addItem(.separator())
        for p in SurfaceMIDI.portNames() { add(p, #selector(pickPort(_:)), to: ports, on: bridge.extenderPort == p).representedObject = p }
        add("Mixer", nil).submenu = mixers
        add("Layer (REC Buttons)", nil).submenu = layers
        add("Faders Control (SELECT Buttons)", nil).submenu = sends
        add("Mixing Surface", #selector(openVirtualSurface), on: bridge.virtualSurfaceOpen, key: "m")
        add("Settings…", #selector(openSettings), key: ",")
        add("Extender Port", nil).submenu = ports
        add("Reconnect", #selector(reconnect), tip: "Reopen the connections to the mixer and the Extender. No levels are sent to the mixer.")
        add("Resend Everything to the Extender", #selector(resend), tip: "Redraw the displays and lights, and put the motors back on the mixer's levels.")
        menu.addItem(.separator())
        add(checking ? "Checking for Updates…" : Updater.shared.available.map { "⬆︎ Install Update to v\($0.version)…" } ?? "Check for Updates…",
            checking ? nil : #selector(checkForUpdates))
        add("Update Source…", #selector(editUpdateSource))
        add("Show Log", #selector(showLog))
        add("MixingSurface on GitHub", #selector(openGitHub))
        info("MixingSurface \(AppVersion.version) (built \(AppVersion.built))")
        let quit = NSMenuItem(title: "Quit MixingSurface", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func showProblem(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let code = ErrorCode(rawValue: raw), let e = bridge.problems[code] else { return }
        ErrorReporter.show(e)
    }
    @objc private func pickMixer(_ s: NSMenuItem) {
        guard let m = (s.representedObject as? String).flatMap(MixerModel.init(rawValue:)), m != bridge.mixer else { return }
        settings?.window?.makeFirstResponder(nil)       // save what's being typed to the mixer it was typed for
        bridge.mixer = m
        settings?.refresh()
        virtualSurface?.refresh()
        refreshTitle()
        if bridge.mixerAddress.isEmpty { openSettings() }
    }
    @objc private func pickLayer(_ s: NSMenuItem) { bridge.controller.show(layer: s.tag) }
    @objc private func pickBus(_ s: NSMenuItem) { bridge.controller.show(bus: bridge.controller.layout.bus(s.tag, on: bridge.controller.model)) }
    @objc private func pickPort(_ s: NSMenuItem) { bridge.extenderPort = s.representedObject as? String }
    @objc private func reconnect() { bridge.reconnect() }
    @objc private func resend() { bridge.controller.repaintAll() }
    @objc func openVirtualSurface() {
        if virtualSurface == nil {
            virtualSurface = VirtualSurfaceWindow(bridge: bridge) { [weak self] in self?.openSettings() }
            virtualSurface?.window?.center()
        }
        virtualSurface?.open()
        refreshTitle()
    }
    @objc func openSettings() {
        if settings == nil { settings = SettingsWindow(bridge: bridge); settings?.window?.center() }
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

/// The menu bar app has no menu bar of its own, but ⌘C/⌘V/⌘A in Settings
/// only work when an Edit menu exists.
func editMenu() -> NSMenu {
    let main = NSMenu(), holder = NSMenuItem(), edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    holder.submenu = edit
    main.addItem(holder)
    return main
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.mainMenu = editMenu()
app.setActivationPolicy(.accessory)
app.run()
