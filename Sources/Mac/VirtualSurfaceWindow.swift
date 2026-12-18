import AppKit

/// An on-screen Behringer X-Touch Extender for using and testing MixingSurface
/// without (or alongside) the physical hardware. Drives the exact same
/// `Controller.handle(_:)` events and displays the exact same `StripView` state
/// and meter steps as the MIDI surface.
final class VirtualSurfaceWindow: NSWindowController, NSWindowDelegate {
    /// What the window and its menu items are called.
    static let name = "Virtual Extender Surface"

    private let bridge: Bridge
    private let onOpenSettings: () -> Void
    private let onOpenMonitor: () -> Void
    private var strips: [StripControlView] = []

    private let statusDot = NSView()
    private let mixerLabel = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let modeBadge = NSTextField(labelWithString: "")
    private let backButton = NSButton(title: "◀ Back", target: nil, action: nil)
    private let monitorButton = NSButton(title: "Monitor", target: nil, action: nil)
    private let settingsButton = NSButton(title: "Settings…", target: nil, action: nil)

    private var meterSteps = Array(repeating: 0, count: MCU.strips)
    private var clipLit = Array(repeating: false, count: MCU.strips)
    private var decayTimer: Timer?

    init(bridge: Bridge, onOpenSettings: @escaping () -> Void = {}, onOpenMonitor: @escaping () -> Void = {}) {
        self.bridge = bridge
        self.onOpenSettings = onOpenSettings
        self.onOpenMonitor = onOpenMonitor
        let size = NSSize(width: 860, height: 566)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = Self.name
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1)
        super.init(window: w)
        w.delegate = self
        w.contentView = build(size: size)
        refresh()
    }
    required init?(coder: NSCoder) { nil }
    deinit { decayTimer?.invalidate() }

    private func build(size: NSSize) -> NSView {
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1).cgColor

        // Top status bar
        let header = FlippedView(frame: NSRect(x: 0, y: 0, width: size.width, height: 42))
        header.wantsLayer = true
        header.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.085, blue: 0.10, alpha: 1).cgColor
        root.addSubview(header)

        let dividerTop = NSView(frame: NSRect(x: 0, y: 41, width: size.width, height: 1))
        dividerTop.wantsLayer = true
        dividerTop.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        header.addSubview(dividerTop)

        statusDot.frame = NSRect(x: 16, y: 16, width: 10, height: 10)
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 5
        header.addSubview(statusDot)

        mixerLabel.frame = NSRect(x: 34, y: 12, width: 250, height: 18)
        mixerLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        mixerLabel.textColor = NSColor(white: 0.90, alpha: 1)
        mixerLabel.lineBreakMode = .byTruncatingTail
        header.addSubview(mixerLabel)

        modeBadge.frame = NSRect(x: 288, y: 12, width: 310, height: 18)
        modeBadge.font = .systemFont(ofSize: 12, weight: .medium)
        modeBadge.alignment = .center
        modeBadge.lineBreakMode = .byTruncatingTail
        header.addSubview(modeBadge)

        backButton.frame = NSRect(x: 604, y: 9, width: 72, height: 24)
        backButton.bezelStyle = .rounded
        backButton.controlSize = .small
        backButton.target = self
        backButton.action = #selector(closeOpenedChannel)
        backButton.isHidden = true
        header.addSubview(backButton)

        monitorButton.frame = NSRect(x: 684, y: 9, width: 74, height: 24)
        monitorButton.bezelStyle = .rounded
        monitorButton.controlSize = .small
        monitorButton.target = self
        monitorButton.action = #selector(openMonitorClicked)
        header.addSubview(monitorButton)

        settingsButton.frame = NSRect(x: 766, y: 9, width: 80, height: 24)
        settingsButton.bezelStyle = .rounded
        settingsButton.controlSize = .small
        settingsButton.target = self
        settingsButton.action = #selector(openSettingsClicked)
        header.addSubview(settingsButton)

        // 8 hardware strips
        let stripWidth: CGFloat = 104
        let startX: CGFloat = 14
        for i in 0..<MCU.strips {
            let strip = StripControlView(index: i, frame: NSRect(x: startX + CGFloat(i) * stripWidth, y: 42, width: stripWidth, height: 500))
            strip.onEvent = { [weak self] event in self?.bridge.controller.handle(event) }
            strips.append(strip)
            root.addSubview(strip)
        }

        // Footer hint bar
        let footer = FlippedView(frame: NSRect(x: 0, y: 542, width: size.width, height: 24))
        footer.wantsLayer = true
        footer.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.085, blue: 0.10, alpha: 1).cgColor
        root.addSubview(footer)

        let dividerBottom = NSView(frame: NSRect(x: 0, y: 0, width: size.width, height: 1))
        dividerBottom.wantsLayer = true
        dividerBottom.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        footer.addSubview(dividerBottom)

        hint.frame = NSRect(x: 14, y: 4, width: size.width - 28, height: 16)
        hint.font = .systemFont(ofSize: 10.5, weight: .regular)
        hint.textColor = NSColor(white: 0.52, alpha: 1)
        hint.alignment = .center
        footer.addSubview(hint)

        return root
    }

    func open() {
        bridge.virtualSurfaceOpen = true
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ note: Notification) {
        releaseAll()
        decayTimer?.invalidate(); decayTimer = nil
        meterSteps = Array(repeating: 0, count: MCU.strips)
        clipLit = Array(repeating: false, count: MCU.strips)
        bridge.virtualSurfaceOpen = false
    }

    func releaseAll() {
        for s in strips { s.releaseHeldControls() }
    }

    func refresh(_ views: [StripView]? = nil) {
        let c = bridge.controller
        let current = views ?? c.views()
        window?.title = "\(Self.name) — \(c.model.name)\(bridge.showLocked ? " (Show Lock)" : "")"

        let online = c.mixerOnline
        statusDot.layer?.backgroundColor = (bridge.mixerPaused
            ? NSColor(srgbRed: 0.95, green: 0.72, blue: 0.22, alpha: 1)
            : online
            ? NSColor(srgbRed: 0.22, green: 0.82, blue: 0.42, alpha: 1)
            : NSColor(srgbRed: 0.50, green: 0.52, blue: 0.56, alpha: 1)).cgColor
        if bridge.mixerPaused {
            mixerLabel.stringValue = bridge.mixerAddress.isEmpty
                ? "\(c.model.name) · Paused"
                : "\(c.model.name) · Paused (\(bridge.mixerAddress))"
        } else if online {
            let taper = c.law == .linear ? "Linear" : "Audio"
            let scene = c.currentScene.map { "Sc \($0)" } ?? ""
            mixerLabel.stringValue = [c.model.name, bridge.mixerAddress, taper, scene].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            mixerLabel.stringValue = bridge.mixerAddress.isEmpty
                ? "\(c.model.name) · No address set"
                : "\(c.model.name) · Not connected (\(bridge.mixerAddress))"
        }

        hint.stringValue = "Drag faders · Drag or scroll knobs · Hold = 0.5 s · " + c.jobsLine
        if let opened = c.opened, let info = c.pageInfo {
            modeBadge.stringValue = "OPEN: \(c.name(opened))  ·  Page \(info.page)/\(info.count) (\(info.title))"
            modeBadge.textColor = NSColor(srgbRed: 0.35, green: 0.88, blue: 0.96, alpha: 1)
            backButton.isHidden = false
        } else if let spilled = c.spilled {
            modeBadge.stringValue = "SPILL: \(c.name(spilled))'s sends   ·   Layer \(c.layerTitle(c.layer))"
            modeBadge.textColor = NSColor(srgbRed: 0.98, green: 0.55, blue: 0.85, alpha: 1)
            backButton.isHidden = true
        } else if let bus = c.bus {
            modeBadge.stringValue = "SENDS → \(c.name(bus.master))   ·   Layer \(c.layerTitle(c.layer))"
            modeBadge.textColor = NSColor(srgbRed: 0.98, green: 0.78, blue: 0.25, alpha: 1)
            backButton.isHidden = true
        } else {
            modeBadge.stringValue = "Layer \(c.layerTitle(c.layer))   ·   Main Mix (LR)"
            modeBadge.textColor = NSColor(white: 0.78, alpha: 1)
            backButton.isHidden = true
        }

        for i in 0..<MCU.strips {
            guard i < current.count, i < strips.count else { continue }
            let bus = c.layout.bus(i, on: c.model)
            let busShort = bus.map(Self.shortBusLabel) ?? ""
            let role: StripControlView.MasterRole = (c.layout.keepLROnStrip8 && i == MCU.strips - 1 && c.spilled == nil)
                ? (c.bus != nil ? .busMaster : .mainLR)
                : .normal
            strips[i].apply(current[i], layerTag: c.recTag(i), layerTip: c.hint(.rec, i), busTag: busShort, busTip: c.hint(.select, i), knobTip: c.hint(.knob, i), masterRole: role)
        }
    }

    func meterStep(strip: Int, step: Int) {
        guard (0..<MCU.strips).contains(strip) else { return }
        if step == MCU.clip {
            clipLit[strip] = true
            meterSteps[strip] = 12
        } else if step == MCU.clipOff {
            clipLit[strip] = false
        } else if step > 0 {
            meterSteps[strip] = max(meterSteps[strip], min(step, 12))
        }
        strips[strip].setMeter(step: meterSteps[strip], clip: clipLit[strip])
        ensureDecayTimer()
    }

    private func ensureDecayTimer() {
        guard decayTimer == nil, meterSteps.contains(where: { $0 > 0 }) else { return }
        let t = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in self?.decayMeters() }
        RunLoop.main.add(t, forMode: .common)
        decayTimer = t
    }

    private func decayMeters() {
        var any = false
        for i in 0..<MCU.strips where meterSteps[i] > 0 {
            meterSteps[i] = max(0, meterSteps[i] - 1)
            strips[i].setMeter(step: meterSteps[i], clip: clipLit[i])
            if meterSteps[i] > 0 { any = true }
        }
        if !any { decayTimer?.invalidate(); decayTimer = nil }
    }

    private static func shortBusLabel(_ b: Bus) -> String {
        switch b {
        case .aux(let n): return "A\(n)"
        case .fx(let n): return "F\(n)"
        }
    }

    @objc private func closeOpenedChannel() {
        bridge.controller.handle(.knobPress(0, true))
        bridge.controller.handle(.knobPress(0, false))
    }

    @objc private func openMonitorClicked() { onOpenMonitor() }
    @objc private func openSettingsClicked() { onOpenSettings() }
}

// MARK: - Strip View

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class StripControlView: NSView {
    enum MasterRole: Equatable { case normal, mainLR, busMaster }

    let index: Int
    var onEvent: (SurfaceEvent) -> Void = { _ in }

    private let dividerLine = NSView()
    private let topAccent = NSView()
    private let scribble = ScribbleView(frame: NSRect(x: 7, y: 10, width: 90, height: 48))
    private let knob = KnobView(frame: NSRect(x: 20, y: 63, width: 64, height: 60))
    private let recButton = HardwareButton(label: "REC", litColor: NSColor(srgbRed: 0.88, green: 0.22, blue: 0.22, alpha: 1), frame: NSRect(x: 12, y: 128, width: 80, height: 24))
    private let soloButton = HardwareButton(label: "SOLO", litColor: NSColor(srgbRed: 0.95, green: 0.72, blue: 0.08, alpha: 1), frame: NSRect(x: 12, y: 158, width: 80, height: 24))
    private let muteButton = HardwareButton(label: "MUTE", litColor: NSColor(srgbRed: 0.86, green: 0.19, blue: 0.18, alpha: 1), frame: NSRect(x: 12, y: 188, width: 80, height: 24))
    private let selectButton = HardwareButton(label: "SELECT", litColor: NSColor(srgbRed: 0.14, green: 0.70, blue: 0.64, alpha: 1), frame: NSRect(x: 12, y: 218, width: 80, height: 24))
    private let faderMeter = FaderMeterView(frame: NSRect(x: 6, y: 250, width: 92, height: 226))
    private let numberLabel = NSTextField(labelWithString: "")
    private var currentRole: MasterRole = .normal

    override var isFlipped: Bool { true }

    init(index: Int, frame: NSRect) {
        self.index = index
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(srgbRed: 0.125, green: 0.133, blue: 0.155, alpha: 1).cgColor

        if index > 0 {
            dividerLine.frame = NSRect(x: 0, y: 6, width: 1, height: frame.height - 12)
            dividerLine.wantsLayer = true
            dividerLine.layer?.backgroundColor = NSColor(white: 1, alpha: 0.06).cgColor
            addSubview(dividerLine)
        }

        topAccent.frame = NSRect(x: 2, y: 0, width: frame.width - 2, height: 3)
        topAccent.wantsLayer = true
        topAccent.isHidden = true
        addSubview(topAccent)

        addSubview(scribble)
        addSubview(knob)
        addSubview(recButton)
        addSubview(soloButton)
        addSubview(muteButton)
        addSubview(selectButton)
        addSubview(faderMeter)

        numberLabel.stringValue = "\(index + 1)"
        numberLabel.frame = NSRect(x: 0, y: 478, width: frame.width, height: 16)
        numberLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        numberLabel.textColor = NSColor(srgbRed: 0.42, green: 0.44, blue: 0.48, alpha: 1)
        numberLabel.alignment = .center
        addSubview(numberLabel)

        knob.onTurn = { [weak self] clicks in if let self { self.onEvent(.knob(self.index, clicks)) } }
        knob.onPress = { [weak self] down in if let self { self.onEvent(.knobPress(self.index, down)) } }
        recButton.onPress = { [weak self] down in if let self { self.onEvent(.rec(self.index, down)) } }
        soloButton.onPress = { [weak self] down in if let self { self.onEvent(.solo(self.index, down)) } }
        muteButton.onPress = { [weak self] down in if let self { self.onEvent(.mute(self.index, down)) } }
        selectButton.onPress = { [weak self] down in if let self { self.onEvent(.select(self.index, down)) } }
        faderMeter.onTouch = { [weak self] down in if let self { self.onEvent(.touch(self.index, down)) } }
        faderMeter.onFader = { [weak self] pos in if let self { self.onEvent(.fader(self.index, pos)) } }
    }
    required init?(coder: NSCoder) { nil }

    func apply(_ v: StripView, layerTag: String, layerTip: String, busTag: String, busTip: String, knobTip: String, masterRole: MasterRole = .normal) {
        if masterRole != currentRole { applyRole(masterRole) }
        scribble.update(top: v.top, bottom: v.bottom, colour: v.colour)
        knob.ring = v.ring; knob.toolTip = knobTip
        recButton.isLit = v.rec; recButton.subLabel = layerTag; recButton.toolTip = layerTip
        soloButton.isLit = v.solo
        muteButton.isLit = v.mute
        selectButton.isLit = v.select; selectButton.subLabel = busTag; selectButton.toolTip = busTip
        faderMeter.fader = v.fader
    }

    private func applyRole(_ role: MasterRole) {
        currentRole = role
        switch role {
        case .normal:
            layer?.backgroundColor = NSColor(srgbRed: 0.125, green: 0.133, blue: 0.155, alpha: 1).cgColor
            dividerLine.frame = NSRect(x: 0, y: 6, width: 1, height: bounds.height - 12)
            dividerLine.layer?.backgroundColor = NSColor(white: 1, alpha: 0.06).cgColor
            topAccent.isHidden = true
            numberLabel.stringValue = "\(index + 1)"
            numberLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
            numberLabel.textColor = NSColor(srgbRed: 0.42, green: 0.44, blue: 0.48, alpha: 1)
            faderMeter.capStyle = .channel
        case .mainLR:
            layer?.backgroundColor = NSColor(srgbRed: 0.165, green: 0.145, blue: 0.165, alpha: 1).cgColor
            dividerLine.frame = NSRect(x: 0, y: 0, width: 2, height: bounds.height)
            dividerLine.layer?.backgroundColor = NSColor(srgbRed: 0.86, green: 0.30, blue: 0.30, alpha: 0.78).cgColor
            topAccent.layer?.backgroundColor = NSColor(srgbRed: 0.88, green: 0.26, blue: 0.26, alpha: 0.92).cgColor
            topAccent.isHidden = false
            numberLabel.stringValue = "MASTER LR"
            numberLabel.font = .systemFont(ofSize: 9.5, weight: .bold)
            numberLabel.textColor = NSColor(srgbRed: 0.96, green: 0.46, blue: 0.46, alpha: 1)
            faderMeter.capStyle = .mainLR
        case .busMaster:
            layer?.backgroundColor = NSColor(srgbRed: 0.168, green: 0.158, blue: 0.140, alpha: 1).cgColor
            dividerLine.frame = NSRect(x: 0, y: 0, width: 2, height: bounds.height)
            dividerLine.layer?.backgroundColor = NSColor(srgbRed: 0.95, green: 0.74, blue: 0.22, alpha: 0.82).cgColor
            topAccent.layer?.backgroundColor = NSColor(srgbRed: 0.96, green: 0.76, blue: 0.24, alpha: 0.95).cgColor
            topAccent.isHidden = false
            numberLabel.stringValue = "BUS MASTER"
            numberLabel.font = .systemFont(ofSize: 9.5, weight: .bold)
            numberLabel.textColor = NSColor(srgbRed: 0.98, green: 0.80, blue: 0.28, alpha: 1)
            faderMeter.capStyle = .busMaster
        }
    }

    func setMeter(step: Int, clip: Bool) {
        faderMeter.setMeter(step: step, clip: clip)
    }

    func releaseHeldControls() {
        knob.releaseIfHeld()
        recButton.releaseIfHeld()
        soloButton.releaseIfHeld()
        muteButton.releaseIfHeld()
        selectButton.releaseIfHeld()
        faderMeter.releaseIfHeld()
    }
}

// MARK: - Scribble Strip LCD

private final class ScribbleView: NSView {
    private var top = ""
    private var bottom = ""
    private var colour = 0

    private static let topFont = NSFont(name: "Menlo-Bold", size: 12) ?? NSFont.systemFont(ofSize: 12, weight: .bold)
    private static let botFont = NSFont(name: "Menlo-Regular", size: 11.5) ?? NSFont.systemFont(ofSize: 11.5, weight: .regular)

    private let topLabel = NSTextField(labelWithString: "")
    private let bottomLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    private static let palette: [(bg: NSColor, topFg: NSColor, botFg: NSColor)] = [
        (NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1),
         NSColor(srgbRed: 0.42, green: 0.44, blue: 0.48, alpha: 1),
         NSColor(srgbRed: 0.36, green: 0.38, blue: 0.42, alpha: 1)), // 0 Off
        (NSColor(srgbRed: 0.72, green: 0.19, blue: 0.20, alpha: 1),
         NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1),
         NSColor(srgbRed: 0.96, green: 0.92, blue: 0.92, alpha: 1)), // 1 Red
        (NSColor(srgbRed: 0.16, green: 0.56, blue: 0.29, alpha: 1),
         NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1),
         NSColor(srgbRed: 0.92, green: 0.98, blue: 0.94, alpha: 1)), // 2 Green
        (NSColor(srgbRed: 0.85, green: 0.67, blue: 0.17, alpha: 1),
         NSColor(srgbRed: 0.07, green: 0.07, blue: 0.07, alpha: 1),
         NSColor(srgbRed: 0.12, green: 0.11, blue: 0.08, alpha: 1)), // 3 Yellow
        (NSColor(srgbRed: 0.18, green: 0.40, blue: 0.78, alpha: 1),
         NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1),
         NSColor(srgbRed: 0.92, green: 0.95, blue: 1.00, alpha: 1)), // 4 Blue
        (NSColor(srgbRed: 0.62, green: 0.23, blue: 0.63, alpha: 1),
         NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1),
         NSColor(srgbRed: 0.98, green: 0.92, blue: 0.98, alpha: 1)), // 5 Magenta
        (NSColor(srgbRed: 0.16, green: 0.68, blue: 0.73, alpha: 1),
         NSColor(srgbRed: 0.06, green: 0.06, blue: 0.06, alpha: 1),
         NSColor(srgbRed: 0.09, green: 0.12, blue: 0.13, alpha: 1)), // 6 Cyan
        (NSColor(srgbRed: 0.85, green: 0.87, blue: 0.90, alpha: 1),
         NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1),
         NSColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 1)), // 7 White
    ]

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (field, font, y) in [(topLabel, Self.topFont, CGFloat(6)), (bottomLabel, Self.botFont, CGFloat(25))] {
            field.frame = NSRect(x: 4, y: y, width: frame.width - 8, height: 17)
            field.font = font
            field.alignment = .center
            field.lineBreakMode = .byClipping
            field.maximumNumberOfLines = 1
            field.drawsBackground = false
            field.isBordered = false
            field.isEditable = false
            field.isSelectable = false
            addSubview(field)
        }
        topLabel.textColor = Self.palette[0].topFg
        bottomLabel.textColor = Self.palette[0].botFg
    }
    required init?(coder: NSCoder) { nil }

    func update(top: String, bottom: String, colour: Int) {
        let t = String(top.prefix(7)), b = String(bottom.prefix(7))
        let colourChanged = colour != self.colour
        guard t != self.top || b != self.bottom || colourChanged else { return }
        self.top = t; self.bottom = b; self.colour = colour
        topLabel.stringValue = t
        bottomLabel.stringValue = b
        if colourChanged {
            let entry = Self.palette.indices.contains(colour) ? Self.palette[colour] : Self.palette[0]
            topLabel.textColor = entry.topFg
            bottomLabel.textColor = entry.botFg
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let bezel = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        NSColor(srgbRed: 0.05, green: 0.055, blue: 0.07, alpha: 1).setFill()
        bezel.fill()

        let inner = bounds.insetBy(dx: 2, dy: 2)
        let entry = Self.palette.indices.contains(colour) ? Self.palette[colour] : Self.palette[0]
        let lcd = NSBezierPath(roundedRect: inner, xRadius: 3.5, yRadius: 3.5)
        entry.bg.setFill()
        lcd.fill()

        // Subtle LCD top sheen
        NSColor(white: 1, alpha: colour == 0 ? 0.03 : 0.10).setFill()
        NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.height * 0.46), xRadius: 3, yRadius: 3).fill()
    }
}

// MARK: - Rotary Encoder Knob + 11-LED Ring

private final class KnobView: NSView {
    var onTurn: (Int) -> Void = { _ in }
    var onPress: (Bool) -> Void = { _ in }
    var ring: Int? { didSet { if ring != oldValue { needsDisplay = true } } }

    private var pressed = false
    private var startPoint = NSPoint.zero
    private var lastPoint = NSPoint.zero
    private var dragAccum: CGFloat = 0
    private var scrollAccum: CGFloat = 0

    override var isFlipped: Bool { true }

    func releaseIfHeld() {
        guard pressed else { return }
        pressed = false
        needsDisplay = true
        onPress(false)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pressed = true
        startPoint = p
        lastPoint = p
        dragAccum = 0
        needsDisplay = true
        onPress(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed else { return }
        let p = convert(event.locationInWindow, from: nil)
        let dy = lastPoint.y - p.y      // up is clockwise (+)
        let dx = p.x - lastPoint.x      // right is clockwise (+)
        lastPoint = p
        if hypot(p.x - startPoint.x, p.y - startPoint.y) < 4 { return }
        dragAccum += dy + dx * 0.5
        let step: CGFloat = 6
        let clicks = Int(dragAccum / step)
        if clicks != 0 {
            dragAccum -= CGFloat(clicks) * step
            onTurn(clicks)
        }
    }

    override func mouseUp(with event: NSEvent) {
        releaseIfHeld()
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        scrollAccum += delta
        let step: CGFloat = 10
        let clicks = Int(scrollAccum / step)
        if clicks != 0 {
            scrollAccum -= CGFloat(clicks) * step
            onTurn(clicks)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let cx = bounds.midX
        let cy = bounds.midY + 2
        let ledRadius: CGFloat = 24
        let knobRadius: CGFloat = 16

        // 11 LED dots from -135 deg to +135 deg (1 = 7:30, 6 = 12:00, 11 = 4:30)
        for pos in 1...11 {
            let deg = -135.0 + Double(pos - 1) * 27.0
            let rad = (deg - 90.0) * .pi / 180.0
            let lx = cx + cos(rad) * ledRadius
            let ly = cy + sin(rad) * ledRadius
            let lit = ring == pos
            let dotR: CGFloat = (pos == 6 && lit) ? 2.8 : (lit ? 2.5 : 1.9)
            if lit {
                NSColor(srgbRed: 1.0, green: 0.78, blue: 0.25, alpha: 0.35).setFill()
                NSBezierPath(ovalIn: NSRect(x: lx - 4.8, y: ly - 4.8, width: 9.6, height: 9.6)).fill()
                NSColor(srgbRed: 1.0, green: 0.86, blue: 0.40, alpha: 1).setFill()
            } else {
                NSColor(white: 0.25, alpha: 1).setFill()
            }
            NSBezierPath(ovalIn: NSRect(x: lx - dotR, y: ly - dotR, width: dotR * 2, height: dotR * 2)).fill()
        }

        // Knob shadow & outer rim
        let outerRect = NSRect(x: cx - knobRadius, y: cy - knobRadius, width: knobRadius * 2, height: knobRadius * 2)
        NSColor(white: 0.04, alpha: 0.75).setFill()
        NSBezierPath(ovalIn: outerRect.offsetBy(dx: 0, dy: 1.5)).fill()

        let bodyRect = pressed ? outerRect.insetBy(dx: 0.8, dy: 0.8) : outerRect
        let grad = NSGradient(starting: NSColor(srgbRed: 0.29, green: 0.31, blue: 0.35, alpha: 1),
                              ending: NSColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: 1))
        grad?.draw(in: NSBezierPath(ovalIn: bodyRect), angle: 90)

        let cap = bodyRect.insetBy(dx: 3, dy: 3)
        NSColor(srgbRed: 0.19, green: 0.205, blue: 0.24, alpha: 1).setFill()
        NSBezierPath(ovalIn: cap).fill()

        let rim = NSBezierPath(ovalIn: bodyRect.insetBy(dx: 0.5, dy: 0.5))
        rim.lineWidth = pressed ? 1.5 : 1.0
        (pressed ? NSColor(srgbRed: 0.35, green: 0.84, blue: 0.95, alpha: 0.9) : NSColor(white: 1, alpha: 0.16)).setStroke()
        rim.stroke()

        // Pointer notch matching the lit ring position if available
        if let r = ring {
            let deg = -135.0 + Double(r - 1) * 27.0
            let rad = (deg - 90.0) * .pi / 180.0
            let path = NSBezierPath()
            path.move(to: NSPoint(x: cx + cos(rad) * 5, y: cy + sin(rad) * 5))
            path.line(to: NSPoint(x: cx + cos(rad) * 12, y: cy + sin(rad) * 12))
            path.lineWidth = 2
            path.lineCapStyle = .round
            NSColor(white: 0.88, alpha: 0.9).setStroke()
            path.stroke()
        }
    }
}

// MARK: - Illuminated Hardware Button

private final class HardwareButton: NSView {
    let label: String
    let litColor: NSColor
    var onPress: (Bool) -> Void = { _ in }
    var isLit = false { didSet { if isLit != oldValue { syncLabels(); needsDisplay = true } } }
    var subLabel = "" { didSet { if subLabel != oldValue { syncLabels() } } }
    private var pressed = false

    private static let titleFont = NSFont.systemFont(ofSize: 10.5, weight: .bold)
    private static let subFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
    private let titleLabel = NSTextField(labelWithString: "")
    private let subField = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    init(label: String, litColor: NSColor, frame: NSRect) {
        self.label = label
        self.litColor = litColor
        super.init(frame: frame)
        for (field, font) in [(titleLabel, Self.titleFont), (subField, Self.subFont)] {
            field.font = font
            field.lineBreakMode = .byClipping
            field.maximumNumberOfLines = 1
            field.drawsBackground = false
            field.isBordered = false
            field.isEditable = false
            field.isSelectable = false
            addSubview(field)
        }
        titleLabel.stringValue = label
        subField.alignment = .right
        syncLabels()
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
    }

    private func syncLabels() {
        let face = bounds.insetBy(dx: 1.5, dy: 1.5)
        let hasSub = !subLabel.isEmpty
        titleLabel.alignment = hasSub ? .left : .center
        titleLabel.frame = NSRect(
            x: hasSub ? face.minX + 8 : face.minX,
            y: face.minY + 4,
            width: hasSub ? face.width - 16 : face.width,
            height: 14
        )
        subField.stringValue = subLabel
        subField.isHidden = !hasSub
        subField.frame = NSRect(x: face.minX + 6, y: face.minY + 4.5, width: face.width - 12, height: 13)

        if isLit {
            if label == "SOLO" {
                titleLabel.textColor = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.07, alpha: 1)
                subField.textColor = NSColor(srgbRed: 0.16, green: 0.14, blue: 0.06, alpha: 1)
            } else {
                titleLabel.textColor = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1)
                subField.textColor = NSColor(srgbRed: 0.92, green: 0.92, blue: 0.92, alpha: 1)
            }
        } else {
            titleLabel.textColor = NSColor(srgbRed: 0.72, green: 0.73, blue: 0.76, alpha: 1)
            subField.textColor = NSColor(srgbRed: 0.44, green: 0.45, blue: 0.49, alpha: 1)
        }
    }

    func releaseIfHeld() {
        guard pressed else { return }
        pressed = false
        needsDisplay = true
        onPress(false)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        needsDisplay = true
        onPress(true)
    }

    override func mouseUp(with event: NSEvent) {
        releaseIfHeld()
    }

    override func draw(_ dirtyRect: NSRect) {
        let bezel = NSBezierPath(roundedRect: bounds, xRadius: 4.5, yRadius: 4.5)
        NSColor(srgbRed: 0.06, green: 0.065, blue: 0.08, alpha: 1).setFill()
        bezel.fill()

        let face = bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = NSBezierPath(roundedRect: face, xRadius: 3.5, yRadius: 3.5)
        if isLit {
            litColor.setFill()
            path.fill()
            if pressed {
                NSColor(white: 0, alpha: 0.16).setFill()
                path.fill()
            }
        } else {
            NSColor(srgbRed: pressed ? 0.24 : 0.19, green: pressed ? 0.26 : 0.20, blue: pressed ? 0.30 : 0.24, alpha: 1).setFill()
            path.fill()
        }

        NSColor(white: 1, alpha: isLit ? 0.25 : 0.08).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }
}

// MARK: - Motorized Fader + 12-Segment LED Meter

private final class FaderMeterView: NSView {
    enum CapStyle: Equatable { case channel, mainLR, busMaster }

    var onTouch: (Bool) -> Void = { _ in }
    var onFader: (Int) -> Void = { _ in }
    var fader: Int? { didSet { if fader != oldValue && !dragging { needsDisplay = true } } }
    var capStyle: CapStyle = .channel { didSet { if capStyle != oldValue { needsDisplay = true } } }

    private var meterStep = 0
    private var clip = false
    private var dragging = false
    private var dragPosition = 0
    private var grabOffset: CGFloat = 0

    private let trackTop: CGFloat = 22
    private let trackBottom: CGFloat = 204
    private let trackX: CGFloat = 66

    private static let tickFont = NSFont.systemFont(ofSize: 8, weight: .regular)
    private static let majorTickFont = NSFont.systemFont(ofSize: 8, weight: .bold)

    override var isFlipped: Bool { true }

    /// dB ticks computed from `Levels` audio taper so 0 dB sits at the exact mixer position.
    private static let ticks: [(label: String, fraction: CGFloat, major: Bool)] = [
        ("+10", CGFloat(Levels.raw(db: 10, law: .audio)) / 16383, false),
        ("+5",  CGFloat(Levels.raw(db: 5, law: .audio)) / 16383, false),
        ("0",   CGFloat(Levels.raw(db: 0, law: .audio)) / 16383, true),
        ("-5",  CGFloat(Levels.raw(db: -5, law: .audio)) / 16383, false),
        ("-10", CGFloat(Levels.raw(db: -10, law: .audio)) / 16383, false),
        ("-20", CGFloat(Levels.raw(db: -20, law: .audio)) / 16383, false),
        ("-40", CGFloat(Levels.raw(db: -40, law: .audio)) / 16383, false),
        ("∞",   0, false),
    ]

    override init(frame: NSRect) {
        super.init(frame: frame)
        for tick in Self.ticks {
            let ty = trackBottom - tick.fraction * (trackBottom - trackTop)
            let field = NSTextField(labelWithString: tick.label)
            field.frame = NSRect(x: 15, y: ty - 5.5, width: 21, height: 11)
            field.font = tick.major ? Self.majorTickFont : Self.tickFont
            field.textColor = tick.major
                ? NSColor(srgbRed: 0.95, green: 0.82, blue: 0.30, alpha: 1)
                : NSColor(srgbRed: 0.48, green: 0.50, blue: 0.54, alpha: 1)
            field.alignment = .right
            field.lineBreakMode = .byClipping
            field.maximumNumberOfLines = 1
            field.drawsBackground = false
            field.isBordered = false
            field.isEditable = false
            field.isSelectable = false
            addSubview(field)
        }
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
    }

    func setMeter(step: Int, clip: Bool) {
        guard step != meterStep || clip != self.clip else { return }
        meterStep = step
        self.clip = clip
        needsDisplay = true
    }

    func releaseIfHeld() {
        guard dragging else { return }
        dragging = false
        needsDisplay = true
        onTouch(false)
    }

    private func y(for position: Int) -> CGFloat {
        let clamped = CGFloat(min(max(position, 0), 0x3FFF)) / 16383
        return trackBottom - clamped * (trackBottom - trackTop)
    }

    private func position(for y: CGFloat) -> Int {
        let clamped = min(max(y, trackTop), trackBottom)
        let frac = (trackBottom - clamped) / (trackBottom - trackTop)
        return min(max(Int((frac * 16383).rounded()), 0), 0x3FFF)
    }

    override func mouseDown(with event: NSEvent) {
        guard let current = fader else { return }
        let p = convert(event.locationInWindow, from: nil)
        let capY = y(for: current)
        // Safety: only grab the fader cap itself so a stray click on the track never jumps a level.
        guard abs(p.x - trackX) <= 24, abs(p.y - capY) <= 20 else { return }
        dragging = true
        dragPosition = current
        grabOffset = p.y - capY
        needsDisplay = true
        onTouch(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let p = convert(event.locationInWindow, from: nil)
        let newPos = position(for: p.y - grabOffset)
        guard newPos != dragPosition else { return }
        dragPosition = newPos
        needsDisplay = true
        onFader(newPos)
    }

    override func mouseUp(with event: NSEvent) {
        releaseIfHeld()
    }

    override func draw(_ dirtyRect: NSRect) {
        // 1. Clip LED + 12-segment meter on left side
        let meterX: CGFloat = 4
        let meterW: CGFloat = 10
        let clipRect = NSRect(x: meterX, y: 6, width: meterW, height: 9)
        (clip ? NSColor(srgbRed: 1.0, green: 0.18, blue: 0.18, alpha: 1) : NSColor(srgbRed: 0.22, green: 0.11, blue: 0.12, alpha: 1)).setFill()
        NSBezierPath(roundedRect: clipRect, xRadius: 2, yRadius: 2).fill()

        for seg in 1...12 {
            // seg 1 at bottom, seg 12 at top
            let sy = 204 - CGFloat(seg - 1) * 15.5
            let rect = NSRect(x: meterX, y: sy - 10, width: meterW, height: 10)
            let lit = meterStep >= seg
            let color: NSColor
            if !lit {
                color = NSColor(srgbRed: 0.16, green: 0.175, blue: 0.20, alpha: 1)
            } else if seg <= 7 {
                color = NSColor(srgbRed: 0.18, green: 0.82, blue: 0.36, alpha: 1)
            } else if seg <= 10 {
                color = NSColor(srgbRed: 0.96, green: 0.78, blue: 0.15, alpha: 1)
            } else {
                color = NSColor(srgbRed: 1.0, green: 0.36, blue: 0.16, alpha: 1)
            }
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
        }

        // 2. Fader scale ticks (labels are NSTextField subviews)
        for tick in Self.ticks {
            let ty = trackBottom - tick.fraction * (trackBottom - trackTop)
            let tickW: CGFloat = tick.major ? 8 : 5
            let tickPath = NSBezierPath()
            tickPath.move(to: NSPoint(x: 45 - tickW, y: ty))
            tickPath.line(to: NSPoint(x: 45, y: ty))
            tickPath.lineWidth = tick.major ? 1.5 : 1.0
            (tick.major ? NSColor(srgbRed: 0.95, green: 0.80, blue: 0.25, alpha: 0.85) : NSColor(white: 0.45, alpha: 0.7)).setStroke()
            tickPath.stroke()
        }

        // 3. Fader track slot
        let slotRect = NSRect(x: trackX - 3, y: trackTop - 6, width: 6, height: (trackBottom - trackTop) + 12)
        NSColor(srgbRed: 0.04, green: 0.045, blue: 0.06, alpha: 1).setFill()
        NSBezierPath(roundedRect: slotRect, xRadius: 3, yRadius: 3).fill()
        NSColor(white: 1, alpha: 0.07).setStroke()
        NSBezierPath(roundedRect: slotRect, xRadius: 3, yRadius: 3).stroke()

        // 4. Sculpted fader cap
        let active = fader != nil
        let pos = dragging ? dragPosition : (fader ?? 0)
        let capY = y(for: pos)
        let capRect = NSRect(x: trackX - 19, y: capY - 14, width: 38, height: 28)

        // Drop shadow
        NSColor(white: 0, alpha: 0.55).setFill()
        NSBezierPath(roundedRect: capRect.offsetBy(dx: 0, dy: 2.5), xRadius: 4, yRadius: 4).fill()

        // Cap body (concave two-half shading like a real studio fader cap)
        let capPath = NSBezierPath(roundedRect: capRect, xRadius: 4, yRadius: 4)
        let topHalf = NSRect(x: capRect.minX, y: capRect.minY, width: capRect.width, height: capRect.height / 2)
        let botHalf = NSRect(x: capRect.minX, y: capRect.midY, width: capRect.width, height: capRect.height / 2)
        NSGraphicsContext.saveGraphicsState()
        capPath.addClip()
        let topLight: NSColor, midDark: NSColor, botLight: NSColor
        switch capStyle {
        case .channel:
            let l: CGFloat = active ? (dragging ? 0.52 : 0.44) : 0.24
            let d: CGFloat = active ? (dragging ? 0.30 : 0.24) : 0.15
            topLight = NSColor(white: l, alpha: 1)
            midDark = NSColor(white: d, alpha: 1)
            botLight = NSColor(white: l - 0.06, alpha: 1)
        case .mainLR:
            let s: CGFloat = active ? (dragging ? 1.12 : 1.0) : 0.55
            topLight = NSColor(srgbRed: min(0.76 * s, 1), green: 0.21 * s, blue: 0.22 * s, alpha: 1)
            midDark  = NSColor(srgbRed: 0.44 * s, green: 0.11 * s, blue: 0.12 * s, alpha: 1)
            botLight = NSColor(srgbRed: min(0.68 * s, 1), green: 0.18 * s, blue: 0.19 * s, alpha: 1)
        case .busMaster:
            let s: CGFloat = active ? (dragging ? 1.12 : 1.0) : 0.55
            topLight = NSColor(srgbRed: min(0.84 * s, 1), green: min(0.64 * s, 1), blue: 0.18 * s, alpha: 1)
            midDark  = NSColor(srgbRed: 0.50 * s, green: 0.37 * s, blue: 0.09 * s, alpha: 1)
            botLight = NSColor(srgbRed: min(0.76 * s, 1), green: min(0.57 * s, 1), blue: 0.15 * s, alpha: 1)
        }
        NSGradient(starting: topLight, ending: midDark)?.draw(in: topHalf, angle: 90)
        NSGradient(starting: midDark, ending: botLight)?.draw(in: botHalf, angle: 90)
        NSGraphicsContext.restoreGraphicsState()

        // Cap outline
        capPath.lineWidth = dragging ? 1.4 : 0.9
        (dragging ? NSColor(srgbRed: 0.35, green: 0.84, blue: 0.98, alpha: 0.95) : NSColor(white: 1, alpha: active ? 0.25 : 0.08)).setStroke()
        capPath.stroke()

        // Center pointer line
        let line = NSBezierPath()
        line.move(to: NSPoint(x: capRect.minX + 4, y: capRect.midY))
        line.line(to: NSPoint(x: capRect.maxX - 4, y: capRect.midY))
        line.lineWidth = 2.0
        (active ? NSColor(white: 0.96, alpha: 0.95) : NSColor(white: 0.42, alpha: 0.7)).setStroke()
        line.stroke()
    }
}
