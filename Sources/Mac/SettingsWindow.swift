import AppKit

/// Settings: the mixer's address, where the Extender is, what each strip controls on each layer, and
/// what the SELECT and SOLO buttons do. Changes apply and save as they're made.
/// Lays out from the top, so the window shows the top of Settings first.
private final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class SettingsWindow: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private let bridge: Bridge, picker: MixerPicker, configurations: ConfigurationsMenu
    private let showLock = NSButton(checkboxWithTitle: Bridge.showLockTitle, target: nil, action: nil)
    private let makePicker = NSPopUpButton(), mixer = NSPopUpButton(), mixerNote = NSTextField(labelWithString: ""), namesNote = NSTextField(labelWithString: "")
    private var lastProfileByMake: [MixerMake: MixerFormat] = [:]
    private let address = NSTextField(), findButton = NSButton(title: "Find Mixers", target: nil, action: nil), channel = NSPopUpButton(), law = NSPopUpButton()
    private let surfacePicker = NSPopUpButton(), extender = NSPopUpButton(), extenderAddress = NSTextField(), extenderNote = NSTextField(labelWithString: "")
    private let layerPicker = NSPopUpButton(), layerName = NSTextField()
    private let layerTitle = NSTextField(labelWithString: "Layer"), selectTitle = NSTextField(labelWithString: "Sends bus")
    private let keepLR = NSButton(checkboxWithTitle: Layout.keepLRTitle, target: nil, action: nil)
    private let follow = NSButton(checkboxWithTitle: Layout.followTitle, target: nil, action: nil)
    private let steal = NSButton(title: Layout.stealTitle, target: nil, action: nil)
    private let keepLRNote = NSTextField(labelWithString: "")
    private let stripsNote = NSTextField(labelWithString: "")
    private let pinnedLRBadge = NSTextField(labelWithString: "🔒 Master LR (pinned)")
    private var stripLabels: [NSTextField] = []
    private var strips: [NSPopUpButton] = [], names: [NSTextField] = [], colours: [NSPopUpButton] = [], buses: [NSPopUpButton] = []
    private let readNames = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let meters = NSButton(checkboxWithTitle: "", target: nil, action: nil), metersNote = NSTextField(labelWithString: "")
    private let softKeys = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let softKeysNote = NSTextField(labelWithString: "")
    private let presence = NSPopUpButton()
    private let needsTouch = NSButton(checkboxWithTitle: Bridge.needsTouchTitle, target: nil, action: nil)
    private let opensSurface = NSButton(checkboxWithTitle: Bridge.opensSurfaceTitle, target: nil, action: nil)
    private var content: NSView?
    private var jobPopups: [Gesture: NSPopUpButton] = [:]
    private let standardJobsButton = NSButton(title: "Standard", target: nil, action: nil)
    private let jobsNote = NSTextField(labelWithString: "")
    /// Channel Pages: which of them is being edited, and what the knobs' menus were filled for.
    private let pageSet = NSPopUpButton(), pagePicker = NSPopUpButton(), pageName = NSTextField(), pagesNote = NSTextField(labelWithString: Layout.pagesNote)
    private let standardPagesButton = NSButton(title: "Standard", target: nil, action: nil)
    private let addPage = NSButton(title: "Add Page", target: nil, action: nil), removePage = NSButton(title: "Remove Page", target: nil, action: nil)
    private let resetButton = NSButton(title: "Restore Standard Layers…", target: nil, action: nil)
    private var knobs: [NSPopUpButton] = []
    private var editing: (set: PageSet, page: Int) = (.input, 0)
    private var knobsFor: (mixer: MixerModel, set: PageSet)?

    init(bridge: Bridge, picker: MixerPicker, configurations: ConfigurationsMenu) {
        self.bridge = bridge; self.picker = picker; self.configurations = configurations
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
                         styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = "MixingSurface Settings"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        // Taller than a laptop's screen with everything in it, so it scrolls when it must.
        let content = build(), page = FlippedView(), scroll = NSScrollView()
        page.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(content)
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        scroll.documentView = page
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: page.topAnchor), content.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: page.leadingAnchor), content.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor),
            page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            page.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)])
        self.content = content
        w.contentView = scroll
        fit()
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    private func label(_ s: String, bold: Bool = false, small: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        if bold { l.font = .boldSystemFont(ofSize: NSFont.systemFontSize) }
        if small { makeSmall(l) }
        return l
    }
    private func makeSmall(_ l: NSTextField) {
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize); l.textColor = .secondaryLabelColor
        l.lineBreakMode = .byWordWrapping; l.maximumNumberOfLines = 0; l.preferredMaxLayoutWidth = 520
    }

    private func build() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)

        showLock.target = self; showLock.action = #selector(showLockChanged)
        stack.addArrangedSubview(showLock)
        stack.addArrangedSubview(label(Bridge.showLockNote, small: true))

        makePicker.addItems(withTitles: MixerMake.allCases.map(\.title))
        makePicker.target = self; makePicker.action = #selector(makePicked)
        mixer.target = self; mixer.action = #selector(mixerPicked)
        address.placeholderString = "192.168.1.60"
        address.delegate = self
        address.widthAnchor.constraint(equalToConstant: 150).isActive = true
        findButton.target = self; findButton.action = #selector(findMixers)
        channel.addItems(withTitles: (1...16).map(String.init))
        law.addItems(withTitles: ["Automatic", "Linear Taper", "Audio Taper"])
        for p in [channel, law] { p.target = self; p.action = #selector(mixerSettingChanged) }
        surfacePicker.addItems(withTitles: SurfaceModel.allCases.map(\.title))
        surfacePicker.target = self; surfacePicker.action = #selector(surfacePicked)
        extender.target = self; extender.action = #selector(extenderPicked)
        extender.widthAnchor.constraint(equalToConstant: 156).isActive = true
        extenderAddress.placeholderString = "192.168.1.70"
        extenderAddress.delegate = self
        extenderAddress.widthAnchor.constraint(equalToConstant: 150).isActive = true
        makeSmall(extenderNote)
        extenderNote.preferredMaxLayoutWidth = 226
        // One grid, so both halves line up.
        let top = NSGridView(views: [
            [label("Mixer", bold: true), NSGridCell.emptyContentView, label("Control Surface", bold: true), NSGridCell.emptyContentView],
            [label("Make"), makePicker, label("Surface"), surfacePicker],
            [label("Profile"), mixer, label("Location"), extender],
            [label("IP address"), NSStackView(views: [address, findButton]), label("IP address"), extenderAddress],
            [label("MIDI channel"), channel, extenderNote, NSGridCell.emptyContentView],
            [label("NRPN fader law"), law, NSGridCell.emptyContentView, NSGridCell.emptyContentView]])
        top.rowSpacing = 6; top.rowAlignment = .firstBaseline
        for c in [0, 2] {
            top.column(at: c).xPlacement = .trailing
            top.mergeCells(inHorizontalRange: NSRange(location: c, length: 2), verticalRange: NSRange(location: 0, length: 1))
            top.cell(atColumnIndex: c, rowIndex: 0).xPlacement = .leading
        }
        top.row(at: 0).bottomPadding = 4
        top.column(at: 2).leadingPadding = 16
        top.mergeCells(inHorizontalRange: NSRange(location: 2, length: 2), verticalRange: NSRange(location: 4, length: 2))
        let note = top.cell(atColumnIndex: 2, rowIndex: 4)
        note.xPlacement = .leading; note.yPlacement = .top; note.rowAlignment = .none
        stack.addArrangedSubview(top)
        makeSmall(mixerNote)
        stack.addArrangedSubview(mixerNote)

        stack.addArrangedSubview(label("Faders", bold: true))
        keepLR.target = self; keepLR.action = #selector(keepLRChanged)
        follow.target = self; follow.action = #selector(followChanged)
        follow.toolTip = Layout.followNote
        steal.target = self; steal.action = #selector(stealLayers)
        steal.controlSize = .small; steal.toolTip = Layout.stealNote
        let choices = NSStackView(views: [keepLR, follow, steal]); choices.spacing = 24
        choices.setCustomSpacing(10, after: follow)
        stack.addArrangedSubview(choices)
        makeSmall(keepLRNote)
        stack.addArrangedSubview(keepLRNote)
        needsTouch.target = self; needsTouch.action = #selector(needsTouchChanged)
        stack.addArrangedSubview(needsTouch)
        let touchNote = NSTextField(labelWithString: Bridge.needsTouchNote)
        makeSmall(touchNote)
        stack.addArrangedSubview(touchNote)
        layerPicker.target = self; layerPicker.action = #selector(layerPicked)
        layerName.delegate = self
        layerName.widthAnchor.constraint(equalToConstant: 170).isActive = true
        let pick = NSStackView(views: [layerTitle, layerPicker, label("Name"), layerName])
        stack.addArrangedSubview(pick)

        pinnedLRBadge.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        pinnedLRBadge.textColor = .systemRed
        var rows: [[NSView]] = [[label("Strip"), label("Controls"), label("Display name"), label("Colour"), selectTitle]]
        for i in 0..<MCU.strips {
            let num = label("\(i + 1)")
            let s = NSPopUpButton(), n = NSTextField(), c = NSPopUpButton(), b = NSPopUpButton()
            c.addItems(withTitles: ["Automatic"] + Layout.colours)
            c.widthAnchor.constraint(equalToConstant: 140).isActive = true
            for p in [s, c, b] { p.tag = i; p.target = self }
            s.action = #selector(stripChanged(_:)); c.action = #selector(colourChanged(_:)); b.action = #selector(busChanged(_:))
            n.tag = i; n.delegate = self
            n.widthAnchor.constraint(equalToConstant: 100).isActive = true
            stripLabels.append(num); strips.append(s); names.append(n); colours.append(c); buses.append(b)
            let controlCell: NSView = i == MCU.strips - 1 ? NSStackView(views: [s, pinnedLRBadge]) : s
            rows.append([num, controlCell, n, c, b])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6; grid.columnSpacing = 10; grid.rowAlignment = .firstBaseline
        stack.addArrangedSubview(grid)
        makeSmall(stripsNote)
        stack.addArrangedSubview(stripsNote)

        standardJobsButton.target = self; standardJobsButton.action = #selector(standardJobs)
        standardJobsButton.controlSize = .small
        standardJobsButton.toolTip = "What these did before they could be changed"
        stack.addArrangedSubview(NSStackView(views: [label(MixerModel.jobsTitle, bold: true), standardJobsButton]))
        var jobRows: [[NSView]] = [[NSGridCell.emptyContentView, label("Press"), label("Hold for half a second")]]
        for b in StripButton.allCases {
            var row: [NSView] = [label(b == .knob ? "Knob" : b.title)]
            for held in [false, true] {
                let p = NSPopUpButton()
                p.target = self; p.action = #selector(jobChanged(_:))
                p.widthAnchor.constraint(equalToConstant: 250).isActive = true
                jobPopups[Gesture(b, held: held)] = p
                row.append(p)
            }
            jobRows.append(row)
        }
        let jobGrid = NSGridView(views: jobRows)
        jobGrid.rowSpacing = 4; jobGrid.columnSpacing = 10; jobGrid.rowAlignment = .firstBaseline
        stack.addArrangedSubview(jobGrid)
        makeSmall(jobsNote)
        stack.addArrangedSubview(jobsNote)

        standardPagesButton.target = self; standardPagesButton.action = #selector(standardPages)
        standardPagesButton.controlSize = .small
        standardPagesButton.toolTip = "These channels' pages as they were before they could be changed"
        stack.addArrangedSubview(NSStackView(views: [label(Layout.pagesTitle, bold: true), standardPagesButton]))
        pageSet.addItems(withTitles: PageSet.allCases.map(\.title))
        pageSet.target = self; pageSet.action = #selector(pagePicked)
        pagePicker.target = self; pagePicker.action = #selector(pagePicked)
        pagePicker.widthAnchor.constraint(equalToConstant: 215).isActive = true
        pageName.delegate = self
        pageName.widthAnchor.constraint(equalToConstant: 160).isActive = true
        stack.addArrangedSubview(NSStackView(views: [pageSet, pagePicker, label("Name"), pageName]))
        knobs = (0..<ChannelPage.knobCount).map { i in
            let p = NSPopUpButton()
            p.tag = i; p.target = self; p.action = #selector(knobChanged(_:))
            p.widthAnchor.constraint(equalToConstant: 225).isActive = true
            return p
        }
        // Knobs 2 to 5, with 6 to 8 beside them.
        let knobGrid = NSGridView(views: (0..<4).map { r in
            [r, r + 4].flatMap { i -> [NSView] in
                knobs.indices.contains(i) ? [label("Knob \(i + 2)"), knobs[i]] : [NSGridCell.emptyContentView, NSGridCell.emptyContentView]
            }
        })
        knobGrid.rowSpacing = 4; knobGrid.columnSpacing = 10; knobGrid.rowAlignment = .firstBaseline
        stack.addArrangedSubview(knobGrid)
        for (b, a) in [(addPage, #selector(pageAdded)), (removePage, #selector(pageRemoved))] { b.controlSize = .small; b.target = self; b.action = a }
        stack.addArrangedSubview(NSStackView(views: [addPage, removePage]))
        makeSmall(pagesNote)
        stack.addArrangedSubview(pagesNote)

        readNames.target = self; readNames.action = #selector(readNamesChanged)
        stack.addArrangedSubview(readNames)
        makeSmall(namesNote)
        stack.addArrangedSubview(namesNote)
        meters.target = self; meters.action = #selector(metersChanged)
        stack.addArrangedSubview(meters)
        makeSmall(metersNote)
        stack.addArrangedSubview(metersNote)
        softKeys.target = self; softKeys.action = #selector(softKeysChanged)
        stack.addArrangedSubview(softKeys)
        softKeysNote.stringValue = MixerModel.softKeysNote
        makeSmall(softKeysNote)
        stack.addArrangedSubview(softKeysNote)
        presence.addItems(withTitles: AppPresence.allCases.map(\.title))
        presence.target = self; presence.action = #selector(presenceChanged)
        stack.addArrangedSubview(NSStackView(views: [label("Show app in"), presence]))
        opensSurface.target = self; opensSurface.action = #selector(opensSurfaceChanged)
        opensSurface.toolTip = Bridge.opensSurfaceNote
        stack.addArrangedSubview(opensSurface)
        resetButton.target = self; resetButton.action = #selector(restore)
        let saved = NSButton(title: "Configurations ▾", target: self, action: #selector(showConfigurations(_:)))
        saved.toolTip = "Save everything that's set now under a name, or load one you saved."
        stack.addArrangedSubview(NSStackView(views: [resetButton, saved]))
        return stack
    }

    private var layer: Int { max(layerPicker.indexOfSelectedItem, 0) }

    /// The strip and SELECT menus list what this mixer has.
    private func fillMenus() {
        let m = bridge.mixer
        for p in strips {
            p.removeAllItems()
            p.addItem(withTitle: "Nothing"); p.lastItem?.representedObject = ""
            for c in m.channels { p.addItem(withTitle: m.defaultName(c)); p.lastItem?.representedObject = c.id }
        }
        for p in buses {
            p.removeAllItems()
            p.addItem(withTitle: "Nothing"); p.lastItem?.representedObject = ""
            for b in m.buses { p.addItem(withTitle: "Sends to " + m.busName(b)); p.lastItem?.representedObject = b.id }
        }
        for (g, p) in jobPopups {
            p.removeAllItems()
            for j in m.jobs { p.addItem(withTitle: j == m.standardJob(g) ? j.title + " (standard)" : j.title); p.lastItem?.representedObject = j.rawValue }
        }
        jobsNote.stringValue = m.jobsNote
        softKeys.title = m.softKeysTitle
        meters.title = m.metersTitle
        metersNote.stringValue = m.metersNote
        readNames.title = m.readNamesTitle
        namesNote.stringValue = m.readNamesNote
        channel.isEnabled = m.fixedMIDIChannel == nil
        law.isEnabled = m.hasFaderLaw
        softKeys.isHidden = m.softKeys == 0
        softKeysNote.isHidden = m.softKeys == 0
    }

    private var shown: MixerModel?

    func refresh() {
        let mixerChanged = shown != bridge.mixer
        if mixerChanged {
            shown = bridge.mixer
            fillMenus()
            layerPicker.removeAllItems()            // start on the new mixer's current layer
        }
        let activeMake = bridge.format.make
        lastProfileByMake[activeMake] = bridge.format
        makePicker.selectItem(at: MixerMake.allCases.firstIndex(of: activeMake) ?? 0)
        mixer.removeAllItems()
        mixer.addItems(withTitles: activeMake.formats.map { $0 == .dmix ? $0.shortTitle : $0.title })
        mixer.selectItem(at: activeMake.formats.firstIndex(of: bridge.format) ?? 0)
        mixerNote.stringValue = bridge.format.note
        address.stringValue = bridge.mixerAddress
        channel.selectItem(at: bridge.midiChannel - 1)
        law.selectItem(at: bridge.faderLaw == nil ? 0 : bridge.faderLaw == .linear ? 1 : 2)
        fillLayerPicker()
        keepLR.state = bridge.layout.keepLROnStrip8 ? .on : .off
        refreshLayer()
        readNames.state = bridge.readsNames ? .on : .off
        needsTouch.state = bridge.needsTouch ? .on : .off
        meters.state = bridge.showsMeters ? .on : .off
        meters.isEnabled = bridge.mixer != .cq || bridge.readsNames
        softKeys.state = bridge.layout.soloPressesSoftKeys ? .on : .off
        for (g, p) in jobPopups { p.selectItem(at: max(p.indexOfItem(withRepresentedObject: bridge.layout.job(g, on: bridge.mixer).rawValue), 0)) }
        refreshPages()
        presence.selectItem(at: AppPresence.allCases.firstIndex(of: bridge.appPresence) ?? 0)
        opensSurface.state = bridge.opensVirtualSurface ? .on : .off
        extenderAddress.stringValue = bridge.extenderAddress
        refreshExtender()
        if mixerChanged { fit() }                   // the notes differ in length
        explain()
        refreshLock()
    }
    /// Disables setup and layout edits while Show Lock is on.
    func refreshLock() {
        let locked = bridge.showLocked, open = !locked
        showLock.state = locked ? .on : .off
        makePicker.isEnabled = open
        mixer.isEnabled = open
        address.isEnabled = open
        findButton.isEnabled = open
        channel.isEnabled = open && bridge.mixer.fixedMIDIChannel == nil
        law.isEnabled = open && bridge.mixer.hasFaderLaw
        surfacePicker.isEnabled = open
        extender.isEnabled = open
        extenderAddress.isEnabled = open && bridge.surfaceModel.supportsNetwork && bridge.extenderOnNetwork
        keepLR.isEnabled = open
        follow.isEnabled = open
        steal.isEnabled = open && bridge.controller.stealable != nil
        needsTouch.isEnabled = open
        layerName.isEnabled = open && !listsMixers
        let l = bridge.layout
        for i in 0..<MCU.strips {
            let lockedLR = l.keepLROnStrip8 && i == MCU.strips - 1
            let c = bridge.controller.channel(layer: layer, strip: i)
            strips[i].isEnabled = open && !lockedLR && !listsMixers
            names[i].isEnabled = open && c != nil
            colours[i].isEnabled = open && c != nil
            buses[i].isEnabled = open
        }
        for p in jobPopups.values { p.isEnabled = open }
        standardJobsButton.isEnabled = open
        let pages = bridge.layout.channelPages(editing.set, on: bridge.mixer)
        pageName.isEnabled = open
        for p in knobs { p.isEnabled = open }
        addPage.isEnabled = open && pages.count < ChannelPage.most
        removePage.isEnabled = open && pages.count > 1
        standardPagesButton.isEnabled = open
        readNames.isEnabled = open
        meters.isEnabled = open && (bridge.mixer != .cq || bridge.readsNames)
        softKeys.isEnabled = open && bridge.mixer.softKeys > 0
        resetButton.isEnabled = open
    }
    private func fit() {
        guard let w = window, let v = content else { return }
        v.layoutSubtreeIfNeeded()
        let titleBar = w.frame.height - w.contentLayoutRect.height
        let room = ((w.screen ?? NSScreen.main)?.visibleFrame.height ?? 900) - titleBar
        w.setContentSize(NSSize(width: v.fittingSize.width + 20, height: min(v.fittingSize.height, room)))       // a stack leaves out its right margin
    }

    private var extenderChoices: [String] = []

    /// Where the Extender is, and whether it's there. Called whenever that may
    /// have changed, so it leaves an address being typed alone.
    func refreshExtender() {
        steal.isEnabled = !bridge.showLocked && bridge.controller.stealable != nil         // the SQ may have just connected
        surfacePicker.selectItem(at: SurfaceModel.allCases.firstIndex(of: bridge.surfaceModel) ?? 0)
        let ports = SurfaceMIDI.portNames(), missing = bridge.extenderPort.map { ports.contains($0) ? [] : [$0] } ?? []
        let choices = ports + missing
        let supportsNet = bridge.surfaceModel.supportsNetwork
        if choices != extenderChoices || extender.numberOfItems == 0 || (supportsNet != (extender.indexOfItem(withTag: 1) >= 0)) {
            extenderChoices = choices
            extender.removeAllItems()
            extender.addItem(withTitle: "USB (Automatic)")
            if supportsNet {
                extender.addItem(withTitle: "Network"); extender.lastItem?.tag = 1
            }
            extender.menu?.addItem(.separator())
            for p in choices {
                let i = NSMenuItem(title: p, action: nil, keyEquivalent: "")
                i.representedObject = p
                extender.menu?.addItem(i)
            }
        }
        if supportsNet && bridge.extenderOnNetwork { extender.selectItem(withTag: 1) }
        else { extender.selectItem(at: max(bridge.extenderPort.map { extender.indexOfItem(withRepresentedObject: $0) } ?? 0, 0)) }
        extenderAddress.isEnabled = !bridge.showLocked && supportsNet && bridge.extenderOnNetwork
        let here = bridge.extenderName != nil
        if here {
            extenderNote.stringValue = bridge.surfaceModel == .iconP1M
                ? "● Connected · Port 1, Bank ◄/► layers, 9th Master fader."
                : "● Connected"
        } else if !supportsNet {
            extenderNote.stringValue = "○ Not connected. Connect iCON P1-M via USB-C (Port 1 auto-picked; Port 4 left for iMAP)."
        } else if bridge.extenderOnNetwork {
            extenderNote.stringValue = NetworkExtender.Place(bridge.extenderAddress) == nil
                ? "Type the address the Extender shows on its displays. Set it to MC, Network and SLAVE."
                : "○ Not connected. Check the address on the Extender's displays, and that it's set to SLAVE."
        } else {
            extenderNote.stringValue = "○ Not connected. Connect it by USB, or choose Network."
        }
        extenderNote.textColor = here ? .systemGreen : .secondaryLabelColor
    }
    func askExtenderAddress() { refreshExtender(); window?.makeFirstResponder(extenderAddress) }

    @objc private func surfacePicked() {
        guard !bridge.showLocked else { refreshExtender(); return }
        let idx = max(surfacePicker.indexOfSelectedItem, 0)
        guard SurfaceModel.allCases.indices.contains(idx) else { return }
        bridge.surfaceModel = SurfaceModel.allCases[idx]
        refreshExtender()
    }

    @objc private func showLockChanged() {
        window?.makeFirstResponder(nil)
        bridge.showLocked = showLock.state == .on
        refreshLock()
    }
    @objc private func extenderPicked() {
        guard !bridge.showLocked else { refreshExtender(); return }
        guard let i = extender.selectedItem else { return }
        window?.makeFirstResponder(nil)
        if i.tag == 1 {
            bridge.extenderOnNetwork = true
            if bridge.extenderAddress.isEmpty { return askExtenderAddress() }
        } else {
            bridge.extenderPort = i.representedObject as? String
            bridge.extenderOnNetwork = false
        }
        refreshExtender()
    }

    /// The layers listed are the mixer's own, which are changed on the mixer.
    private var listsMixers = false
    private func fillLayerPicker() {
        let c = bridge.controller
        let picked = layerPicker.numberOfItems == 0 || c.followsMixer != listsMixers || c.followsMixer && layerPicker.numberOfItems != c.layers.count ? c.layer : min(layer, c.layers.count - 1)
        listsMixers = c.followsMixer
        layerPicker.removeAllItems()
        // NSMenuItems rather than titles, because two layers may share a name.
        for i in c.layers.indices { layerPicker.menu?.addItem(NSMenuItem(title: c.layerTitle(i), action: nil, keyEquivalent: "")) }
        layerPicker.selectItem(at: picked)
    }

    /// From Edit Layers… in the menu: the layer that's on the Extender now.
    func showLayers() {
        layerPicker.selectItem(at: bridge.controller.layer)
        refreshLayer()
        light(layerTitle)
    }
    /// From Edit Faders Control… in the menu.
    func showSends() { light(selectTitle) }

    /// Colours a heading for a moment, to show where to look.
    private func light(_ l: NSTextField) {
        l.superview?.scrollToVisible(l.frame.insetBy(dx: 0, dy: -120))
        l.textColor = .controlAccentColor; l.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { l.textColor = .labelColor; l.font = .systemFont(ofSize: NSFont.systemFontSize) }
    }

    /// Stereo pairs changed on the mixer, so `move` gives some strips other
    /// channels. A name being typed is saved first, to the channel it was for.
    func layersMove(_ move: () -> Void) {
        if let f = (window?.firstResponder as? NSTextView)?.delegate as? NSTextField, f === layerName || names.contains(where: { $0 === f }) {
            window?.makeFirstResponder(nil)
        }
        move()
        fillLayerPicker(); refreshLayer(); explain()
    }

    /// What the two choices above the layers do, as they are now.
    private func explain() {
        let l = bridge.layout, on = l.followsMixer && bridge.mixer == .sq
        follow.isHidden = bridge.mixer != .sq; steal.isHidden = follow.isHidden
        steal.isEnabled = !bridge.showLocked && bridge.controller.stealable != nil
        follow.state = on ? .on : .off
        let text = l.keepLRNote + (!on ? "" : "\n" + (bridge.controller.followsMixer ? Layout.followNote : Layout.followWaiting))
        let strips = bridge.mixer.stripsNote(followingMixer: on)
        guard text != keepLRNote.stringValue || strips != stripsNote.stringValue else { return }
        keepLRNote.stringValue = text; stripsNote.stringValue = strips
        fit()
    }

    private func refreshLayer() {
        let l = bridge.layout
        let all = bridge.controller.layers
        guard all.indices.contains(layer) else { return }
        let open = !bridge.showLocked
        layerName.stringValue = all[layer].name; layerName.isEnabled = open && !listsMixers
        for i in 0..<MCU.strips {
            let lockedLR = l.keepLROnStrip8 && i == MCU.strips - 1
            let c = bridge.controller.channel(layer: layer, strip: i)
            strips[i].selectItem(at: max(strips[i].indexOfItem(withRepresentedObject: c?.id ?? ""), 0))
            strips[i].isEnabled = open && !lockedLR && !listsMixers
            if i == MCU.strips - 1 {
                strips[i].isHidden = lockedLR
                pinnedLRBadge.isHidden = !lockedLR
                stripLabels[i].stringValue = lockedLR ? "8 ★" : "8"
                stripLabels[i].textColor = lockedLR ? .systemRed : .labelColor
            }
            names[i].stringValue = c.flatMap { l.labels[$0.id]?.name } ?? ""
            names[i].placeholderString = c.map { bridge.controller.mixerLabels[$0.id]?.name.nonEmpty ?? bridge.mixer.defaultName($0) } ?? ""
            names[i].isEnabled = open && c != nil; colours[i].isEnabled = open && c != nil
            colours[i].selectItem(at: c.flatMap { l.pickedColour($0) }.map { $0 + 1 } ?? 0)
            colours[i].item(at: 0)?.title = c.flatMap { bridge.controller.mixerLabels[$0.id]?.colour }.map { "Auto (\(Layout.colours[$0]))" } ?? "Automatic"
            buses[i].selectItem(at: max(buses[i].indexOfItem(withRepresentedObject: l.bus(i, on: bridge.mixer)?.id ?? ""), 0))
            buses[i].isEnabled = open
        }
    }

    @objc private func makePicked() {
        guard !bridge.showLocked else { refresh(); return }
        let idx = max(makePicker.indexOfSelectedItem, 0)
        guard MixerMake.allCases.indices.contains(idx) else { return }
        let mk = MixerMake.allCases[idx]
        guard mk != bridge.format.make else { return }
        let target = lastProfileByMake[mk] ?? mk.formats[0]
        window?.makeFirstResponder(nil)
        bridge.format = target
        refresh()
    }
    @objc private func mixerPicked() {
        guard !bridge.showLocked else { refresh(); return }
        let profiles = bridge.format.make.formats
        let f = profiles[max(min(mixer.indexOfSelectedItem, profiles.count - 1), 0)]
        window?.makeFirstResponder(nil)             // save what's being typed to the mixer it was typed for
        bridge.format = f
        refresh()
    }
    /// The same list as Mixer in the menu.
    @objc private func findMixers(_ b: NSButton) {
        guard !bridge.showLocked else { return }
        window?.makeFirstResponder(nil)
        picker.menu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.maxY + 4 : -4), in: b)
    }
    /// The same list as Configurations in the menu.
    @objc private func showConfigurations(_ b: NSButton) {
        window?.makeFirstResponder(nil)             // what's being typed belongs to the one in use
        configurations.refresh { [weak self, weak b] in
            guard let self, let b, b.window?.isVisible == true else { return }
            outsideMainQueue { self.configurations.menu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.maxY + 4 : -4), in: b) }
        }
    }
    @objc private func mixerSettingChanged() {
        guard !bridge.showLocked else { refresh(); return }
        bridge.midiChannel = channel.indexOfSelectedItem + 1
        bridge.faderLaw = [nil, .linear, .audio][max(law.indexOfSelectedItem, 0)]
    }
    @objc private func layerPicked() { refreshLayer() }
    @objc private func keepLRChanged() {
        guard !bridge.showLocked else { refresh(); return }
        let want = keepLR.state == .on
        guard want != bridge.layout.keepLROnStrip8 else { return }
        if bridge.hasStandardLayers || listsMixers {              // own layers that aren't in use stay as they are
            bridge.layout = bridge.layout.withKeepLROnStrip8(want, for: bridge.mixer, rebank: bridge.hasStandardLayers)
            refresh()
            return
        }
        let a = NSAlert()
        a.messageText = want ? "Switch to banks of 7 with Master LR on strip 8?" : "Switch to banks of 8?"
        a.informativeText = want
            ? "Strip 8 will always control Master LR across every layer. You have custom layers — rearrange all 8 layers into standard banks of 7, or keep your current layers? Channel names, colours and sends buses are kept either way."
            : "Strip 8 can now be assigned per layer. You have custom layers — rearrange all 8 layers into standard banks of 8, or keep your current layers? Channel names, colours and sends buses are kept either way."
        a.addButton(withTitle: "Keep Current Layers")
        a.addButton(withTitle: want ? "Use Banks of 7" : "Use Banks of 8")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            bridge.layout = bridge.layout.withKeepLROnStrip8(want, for: bridge.mixer, rebank: false)
        case .alertSecondButtonReturn:
            bridge.layout = bridge.layout.withKeepLROnStrip8(want, for: bridge.mixer, rebank: true)
        default:
            break
        }
        refresh()
    }
    @objc private func followChanged() {
        guard !bridge.showLocked else { refresh(); return }
        let on = follow.state == .on
        layersMove { bridge.layout.followsMixer = on }
    }
    @objc private func stealLayers() {
        guard !bridge.showLocked else { return }
        window?.makeFirstResponder(nil)
        Self.askToSteal(bridge)
    }
    /// From here and from the Layer menu.
    static func askToSteal(_ bridge: Bridge) {
        guard !bridge.showLocked else { return }
        let c = bridge.controller
        guard let s = c.stealable else { return }
        let a = NSAlert()
        a.messageText = StolenLayers.question
        a.informativeText = s.explained(keepLR: c.layout.keepLROnStrip8) { id in c.model.channel(id).map(c.name) ?? id }
        a.addButton(withTitle: "Steal Layers"); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        c.steal(s)
    }
    @objc private func stripChanged(_ p: NSPopUpButton) {
        guard !bridge.showLocked else { refreshLayer(); return }
        if listsMixers || bridge.layout.keepLROnStrip8 && p.tag == MCU.strips - 1 { refreshLayer(); return }
        bridge.layout.layers[layer].strips[p.tag] = p.selectedItem?.representedObject as? String ?? ""
        refreshLayer()
    }
    @objc private func colourChanged(_ p: NSPopUpButton) { guard !bridge.showLocked else { refreshLayer(); return }; relabel(p.tag) }
    @objc private func busChanged(_ p: NSPopUpButton) { guard !bridge.showLocked else { refreshLayer(); return }; bridge.layout.buses[p.tag] = p.selectedItem?.representedObject as? String ?? "" }
    @objc private func readNamesChanged() { guard !bridge.showLocked else { refresh(); return }; bridge.readsNames = readNames.state == .on; refresh() }
    @objc private func needsTouchChanged() { guard !bridge.showLocked else { refresh(); return }; bridge.needsTouch = needsTouch.state == .on }
    @objc private func metersChanged() { guard !bridge.showLocked else { refresh(); return }; bridge.showsMeters = meters.state == .on }
    @objc private func softKeysChanged() { guard !bridge.showLocked else { refresh(); return }; bridge.layout.soloPressesSoftKeys = softKeys.state == .on }
    /// Only what differs from the standard is kept, so the file says what was changed.
    @objc private func jobChanged(_ p: NSPopUpButton) {
        guard !bridge.showLocked else { refresh(); return }
        guard let g = jobPopups.first(where: { $0.value === p })?.key, let j = (p.selectedItem?.representedObject as? String).flatMap(StripJob.init(rawValue:)) else { return }
        bridge.layout.jobs[g.key] = j == bridge.mixer.standardJob(g) ? nil : j.rawValue
    }
    @objc private func standardJobs() { guard !bridge.showLocked else { return }; bridge.layout.jobs = [:]; refresh() }
    // MARK: Channel Pages

    private func refreshPages() {
        let m = bridge.mixer, all = bridge.layout.channelPages(editing.set, on: m)
        editing.page = min(editing.page, max(all.count - 1, 0))
        if knobsFor?.mixer != m || knobsFor?.set != editing.set {
            knobsFor = (m, editing.set)
            for p in knobs {
                p.removeAllItems()
                p.addItem(withTitle: "Nothing"); p.lastItem?.representedObject = ""
                p.menu?.addItem(.separator())
                for k in KnobItem.list(for: editing.set, on: m) {
                    if k.startsGroup { p.menu?.addItem(.separator()) }
                    p.addItem(withTitle: k.title); p.lastItem?.representedObject = k.id
                }
            }
        }
        pageSet.selectItem(at: PageSet.allCases.firstIndex(of: editing.set) ?? 0)
        pagePicker.removeAllItems()
        // NSMenuItems rather than titles, because two pages may share a name.
        for (i, p) in all.enumerated() { pagePicker.menu?.addItem(NSMenuItem(title: "Page \(i + 1): \(p.name)", action: nil, keyEquivalent: "")) }
        pagePicker.selectItem(at: editing.page)
        guard all.indices.contains(editing.page) else { return }
        pageName.stringValue = all[editing.page].name
        for (p, id) in zip(knobs, all[editing.page].knobs) { p.selectItem(at: max(p.indexOfItem(withRepresentedObject: id), 0)) }
        let open = !bridge.showLocked
        pageName.isEnabled = open
        for p in knobs { p.isEnabled = open }
        addPage.isEnabled = open && all.count < ChannelPage.most
        removePage.isEnabled = open && all.count > 1
    }
    private func editPages(_ edit: (inout [ChannelPage]) -> Void) {
        guard !bridge.showLocked else { refreshPages(); return }
        bridge.layout.editPages(editing.set, on: bridge.mixer, edit)
        refreshPages()
    }
    @objc private func pagePicked(_ p: NSPopUpButton) {
        let picked = max(pagePicker.indexOfSelectedItem, 0), set = PageSet.allCases[max(pageSet.indexOfSelectedItem, 0)]
        if pageName.currentEditor() != nil { window?.makeFirstResponder(nil) }          // saves a name being typed, to the page it was for
        editing = p === pageSet ? (set, 0) : (editing.set, picked)
        refreshPages()
    }
    @objc private func knobChanged(_ p: NSPopUpButton) {
        guard !bridge.showLocked else { refreshPages(); return }
        let id = p.selectedItem?.representedObject as? String ?? "", page = editing.page
        if pageName.currentEditor() != nil { window?.makeFirstResponder(nil) }
        editPages { all in if all.indices.contains(page), all[page].knobs.indices.contains(p.tag) { all[page].knobs[p.tag] = id } }
    }
    /// After the one being edited.
    @objc private func pageAdded() {
        guard !bridge.showLocked else { return }
        window?.makeFirstResponder(nil)
        let at = editing.page + 1
        editPages { all in if all.count < ChannelPage.most { all.insert(.new, at: min(at, all.count)) } }
        editing.page = at
        refreshPages()
    }
    @objc private func pageRemoved() {
        guard !bridge.showLocked else { return }
        window?.makeFirstResponder(nil)
        let at = editing.page
        editPages { all in if all.count > 1, all.indices.contains(at) { all.remove(at: at) } }
    }
    @objc private func standardPages() {
        guard !bridge.showLocked else { return }
        window?.makeFirstResponder(nil)
        bridge.layout.pages[editing.set.rawValue] = nil
        refreshPages()
    }

    @objc private func opensSurfaceChanged() { bridge.opensVirtualSurface = opensSurface.state == .on }
    @objc private func presenceChanged() {
        let i = max(presence.indexOfSelectedItem, 0)
        guard AppPresence.allCases.indices.contains(i) else { return }
        bridge.appPresence = AppPresence.allCases[i]
    }

    private func relabel(_ i: Int) {
        guard let c = bridge.controller.channel(layer: layer, strip: i) else { return }
        bridge.layout.labels[c.id] = .init(name: names[i].stringValue, colour: colours[i].indexOfSelectedItem > 0 ? colours[i].indexOfSelectedItem - 1 : nil)
        refreshLayer()
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let f = note.object as? NSTextField else { return }
        guard !bridge.showLocked else { refresh(); return }
        if f === address { bridge.mixerAddress = f.stringValue }
        else if f === extenderAddress { bridge.extenderAddress = f.stringValue; refreshExtender() }
        else if f === layerName {
            guard !listsMixers, f.stringValue != bridge.layout.layers[layer].name else { return }
            bridge.layout.layers[layer].name = f.stringValue
            refresh()
        } else if f === pageName {
            let name = f.stringValue, page = editing.page, all = bridge.layout.channelPages(editing.set, on: bridge.mixer)
            guard all.indices.contains(page), all[page].name != name else { return }
            editPages { $0[page].name = name }
        } else if let i = names.firstIndex(where: { $0 === f }) {
            let c = bridge.controller.channel(layer: layer, strip: i)
            guard f.stringValue != (c.flatMap { bridge.layout.labels[$0.id]?.name } ?? "") else { return }
            relabel(i)
        }
    }

    /// Finish whatever is being typed, so closing the window doesn't lose it.
    func windowWillClose(_ note: Notification) { window?.makeFirstResponder(nil) }

    @objc private func restore() {
        guard !bridge.showLocked else { return }
        let a = NSAlert()
        a.messageText = "Restore the standard layers?"
        a.informativeText = "All 8 layers (in banks of \(bridge.layout.keepLROnStrip8 ? 7 : 8)) and the sends buses go back to how they started. Channel names, colours, Buttons and Knobs and Channel Pages are kept."
        a.addButton(withTitle: "Restore"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        bridge.layout = bridge.layout.restored(for: bridge.mixer)
        refresh()
    }
}
