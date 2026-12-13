import AppKit

/// Settings: the mixer's address, what each strip controls on each layer, and
/// what the SELECT and SOLO buttons do. Changes apply and save as they're made.
final class SettingsWindow: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private let bridge: Bridge
    private let mixer = NSPopUpButton(), mixerNote = NSTextField(labelWithString: ""), namesNote = NSTextField(labelWithString: "")
    private let address = NSTextField(), channel = NSPopUpButton(), law = NSPopUpButton()
    private let layerPicker = NSPopUpButton(), layerName = NSTextField()
    private var strips: [NSPopUpButton] = [], names: [NSTextField] = [], colours: [NSPopUpButton] = [], buses: [NSPopUpButton] = []
    private let readNames = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let meters = NSButton(checkboxWithTitle: "", target: nil, action: nil), metersNote = NSTextField(labelWithString: "")
    private let softKeys = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let presence = NSPopUpButton()

    init(bridge: Bridge) {
        self.bridge = bridge
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
                         styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = "MixingSurface Settings"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        w.contentView = build()
        w.setContentSize(w.contentView?.fittingSize ?? NSSize(width: 600, height: 600))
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

        mixer.addItems(withTitles: MixerModel.allCases.map(\.models))
        mixer.target = self; mixer.action = #selector(mixerPicked)
        address.placeholderString = "192.168.1.60"
        address.delegate = self
        address.widthAnchor.constraint(equalToConstant: 150).isActive = true
        channel.addItems(withTitles: (1...16).map(String.init))
        law.addItems(withTitles: ["Automatic", "Linear Taper", "Audio Taper"])
        for p in [channel, law] { p.target = self; p.action = #selector(mixerSettingChanged) }
        stack.addArrangedSubview(label("Mixer", bold: true))
        let grid1 = NSGridView(views: [[label("Mixer"), mixer], [label("IP address"), address], [label("MIDI channel"), channel], [label("NRPN fader law"), law]])
        grid1.rowSpacing = 6; grid1.column(at: 0).xPlacement = .trailing; grid1.rowAlignment = .firstBaseline
        stack.addArrangedSubview(grid1)
        makeSmall(mixerNote)
        stack.addArrangedSubview(mixerNote)

        stack.addArrangedSubview(label("Faders", bold: true))
        layerPicker.target = self; layerPicker.action = #selector(layerPicked)
        layerName.delegate = self
        layerName.widthAnchor.constraint(equalToConstant: 170).isActive = true
        let pick = NSStackView(views: [label("Layer"), layerPicker, label("Name"), layerName])
        stack.addArrangedSubview(pick)

        var rows: [[NSView]] = [[label("Strip"), label("Controls"), label("Display name"), label("Colour"), label("SELECT button")]]
        for i in 0..<MCU.strips {
            let s = NSPopUpButton(), n = NSTextField(), c = NSPopUpButton(), b = NSPopUpButton()
            c.addItems(withTitles: ["Automatic"] + Layout.colours)
            c.widthAnchor.constraint(equalToConstant: 140).isActive = true
            for p in [s, c, b] { p.tag = i; p.target = self }
            s.action = #selector(stripChanged(_:)); c.action = #selector(colourChanged(_:)); b.action = #selector(busChanged(_:))
            n.tag = i; n.delegate = self
            n.widthAnchor.constraint(equalToConstant: 100).isActive = true
            strips.append(s); names.append(n); colours.append(c); buses.append(b)
            rows.append([label("\(i + 1)"), s, n, c, b])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6; grid.columnSpacing = 10; grid.rowAlignment = .firstBaseline
        stack.addArrangedSubview(grid)
        stack.addArrangedSubview(label("A name and colour belong to the channel, so they follow it to every layer. The display shows 7 characters. "
            + "REC 1–8 pick the layer. SELECT puts that bus's sends on the faders, with its master on the LR strip; press it again for the main mix.", small: true))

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
        stack.addArrangedSubview(label("Left off, they solo (PAFL / Listen) the strip's channel. Check what your SoftKeys do before turning this on: one that recalls a scene would do it from a SOLO button.", small: true))
        presence.addItems(withTitles: AppPresence.allCases.map(\.title))
        presence.target = self; presence.action = #selector(presenceChanged)
        stack.addArrangedSubview(NSStackView(views: [label("Show app in"), presence]))
        let reset = NSButton(title: "Restore Standard Layers…", target: self, action: #selector(restore))
        stack.addArrangedSubview(reset)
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
        softKeys.title = "SOLO buttons press the mixer's SoftKeys 1–\(m.softKeys)"
        mixerNote.stringValue = m == .sq
            ? "The channel and fader law are on the SQ under Utility → General → MIDI."
            : "The CQ always uses MIDI channel 1. Leave the fader law on Automatic, which means audio taper on a CQ."
        meters.title = "Show the \(m.name)'s levels on the Extender's meters"
        metersNote.stringValue = m == .sq
            ? "For inputs, auxes, FX returns and LR, before the fader. The Extender uses one of the mixer's app connections while it's plugged in, for this, solo and opening a channel."
            : "For inputs (before the fader), outputs, FX returns and LR."
        readNames.title = m == .sq ? "Read channel names and colours from the SQ" : "Use the CQ's names, meters, solo and channel settings"
        namesNote.stringValue = "Uses the mixer's own protocol, which Allen & Heath doesn't document. Names you type here win." + (m == .sq ? ""
            : " While the Extender is plugged in, CQ MixPad can't connect from a computer. On an iPad it still can.")
        channel.isEnabled = m.fixedMIDIChannel == nil
    }

    private var shown: MixerModel?

    func refresh() {
        if shown != bridge.mixer {
            shown = bridge.mixer
            fillMenus()
            layerPicker.removeAllItems()            // start on the new mixer's current layer
            if let v = window?.contentView { v.layoutSubtreeIfNeeded(); window?.setContentSize(v.fittingSize) }     // the notes differ in length
        }
        mixer.selectItem(at: MixerModel.allCases.firstIndex(of: bridge.mixer) ?? 0)
        address.stringValue = bridge.mixerAddress
        channel.selectItem(at: bridge.midiChannel - 1)
        law.selectItem(at: bridge.faderLaw == nil ? 0 : bridge.faderLaw == .linear ? 1 : 2)
        let picked = layerPicker.numberOfItems == 0 ? bridge.controller.layer : layer
        layerPicker.removeAllItems()
        // NSMenuItems rather than titles, because two layers may share a name.
        for (i, l) in bridge.layout.layers.enumerated() {
            layerPicker.menu?.addItem(NSMenuItem(title: "\(i + 1): \(l.name)", action: nil, keyEquivalent: ""))
        }
        layerPicker.selectItem(at: picked)
        refreshLayer()
        readNames.state = bridge.readsNames ? .on : .off
        meters.state = bridge.showsMeters ? .on : .off
        meters.isEnabled = bridge.mixer == .sq || bridge.readsNames
        softKeys.state = bridge.layout.soloPressesSoftKeys ? .on : .off
        presence.selectItem(at: AppPresence.allCases.firstIndex(of: bridge.appPresence) ?? 0)
    }

    private func refreshLayer() {
        let l = bridge.layout
        guard l.layers.indices.contains(layer) else { return }
        layerName.stringValue = l.layers[layer].name
        for i in 0..<MCU.strips {
            let c = l.channel(layer: layer, strip: i, on: bridge.mixer)
            strips[i].selectItem(at: max(strips[i].indexOfItem(withRepresentedObject: c?.id ?? ""), 0))
            names[i].stringValue = c.flatMap { l.labels[$0.id]?.name } ?? ""
            names[i].placeholderString = c.map { bridge.controller.mixerLabels[$0.id]?.name.nonEmpty ?? bridge.mixer.defaultName($0) } ?? ""
            names[i].isEnabled = c != nil; colours[i].isEnabled = c != nil
            colours[i].selectItem(at: c.flatMap { l.pickedColour($0) }.map { $0 + 1 } ?? 0)
            colours[i].item(at: 0)?.title = c.flatMap { bridge.controller.mixerLabels[$0.id]?.colour }.map { "Auto (\(Layout.colours[$0]))" } ?? "Automatic"
            buses[i].selectItem(at: max(buses[i].indexOfItem(withRepresentedObject: l.bus(i, on: bridge.mixer)?.id ?? ""), 0))
        }
    }

    @objc private func mixerPicked() {
        let m = MixerModel.allCases[max(mixer.indexOfSelectedItem, 0)]
        window?.makeFirstResponder(nil)             // save what's being typed to the mixer it was typed for
        bridge.mixer = m
        refresh()
    }
    @objc private func mixerSettingChanged() {
        bridge.midiChannel = channel.indexOfSelectedItem + 1
        bridge.faderLaw = [nil, .linear, .audio][max(law.indexOfSelectedItem, 0)]
    }
    @objc private func layerPicked() { refreshLayer() }
    @objc private func stripChanged(_ p: NSPopUpButton) {
        bridge.layout.layers[layer].strips[p.tag] = p.selectedItem?.representedObject as? String ?? ""
        refreshLayer()
    }
    @objc private func colourChanged(_ p: NSPopUpButton) { relabel(p.tag) }
    @objc private func busChanged(_ p: NSPopUpButton) { bridge.layout.buses[p.tag] = p.selectedItem?.representedObject as? String ?? "" }
    @objc private func readNamesChanged() { bridge.readsNames = readNames.state == .on; refresh() }
    @objc private func metersChanged() { bridge.showsMeters = meters.state == .on }
    @objc private func softKeysChanged() { bridge.layout.soloPressesSoftKeys = softKeys.state == .on }
    @objc private func presenceChanged() {
        let i = max(presence.indexOfSelectedItem, 0)
        guard AppPresence.allCases.indices.contains(i) else { return }
        bridge.appPresence = AppPresence.allCases[i]
    }

    private func relabel(_ i: Int) {
        guard let c = bridge.layout.channel(layer: layer, strip: i, on: bridge.mixer) else { return }
        bridge.layout.labels[c.id] = .init(name: names[i].stringValue, colour: colours[i].indexOfSelectedItem > 0 ? colours[i].indexOfSelectedItem - 1 : nil)
        refreshLayer()
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let f = note.object as? NSTextField else { return }
        if f === address { bridge.mixerAddress = f.stringValue }
        else if f === layerName {
            guard f.stringValue != bridge.layout.layers[layer].name else { return }
            bridge.layout.layers[layer].name = f.stringValue
            refresh()
        } else if let i = names.firstIndex(where: { $0 === f }) {
            let c = bridge.layout.channel(layer: layer, strip: i, on: bridge.mixer)
            guard f.stringValue != (c.flatMap { bridge.layout.labels[$0.id]?.name } ?? "") else { return }
            relabel(i)
        }
    }

    /// Finish whatever is being typed, so closing the window doesn't lose it.
    func windowWillClose(_ note: Notification) { window?.makeFirstResponder(nil) }

    @objc private func restore() {
        let a = NSAlert()
        a.messageText = "Restore the standard layers?"
        a.informativeText = "All 8 layers and the SELECT buttons go back to how they started. Channel names and colours are kept."
        a.addButton(withTitle: "Restore"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var l = Layout.standard(bridge.mixer)
        l.labels = bridge.layout.labels
        l.soloPressesSoftKeys = bridge.layout.soloPressesSoftKeys
        bridge.layout = l
        refresh()
    }
}
