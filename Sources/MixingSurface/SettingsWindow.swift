import AppKit

/// Settings: the mixer's address, what each strip controls on each layer, and
/// what the SELECT and SOLO buttons do. Changes apply and save as they're made.
final class SettingsWindow: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private let bridge: Bridge
    private let address = NSTextField(), channel = NSPopUpButton(), law = NSPopUpButton()
    private let layerPicker = NSPopUpButton(), layerName = NSTextField()
    private var strips: [NSPopUpButton] = [], names: [NSTextField] = [], colours: [NSPopUpButton] = [], buses: [NSPopUpButton] = []
    private let softKeys = NSButton(checkboxWithTitle: "SOLO buttons press the mixer's SoftKeys 1–8", target: nil, action: nil)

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
        if small {
            l.font = .systemFont(ofSize: NSFont.smallSystemFontSize); l.textColor = .secondaryLabelColor
            l.lineBreakMode = .byWordWrapping; l.maximumNumberOfLines = 0; l.preferredMaxLayoutWidth = 520
        }
        return l
    }

    private func build() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)

        address.placeholderString = "192.168.1.60"
        address.delegate = self
        address.widthAnchor.constraint(equalToConstant: 150).isActive = true
        channel.addItems(withTitles: (1...16).map(String.init))
        law.addItems(withTitles: ["Automatic", "Linear Taper", "Audio Taper"])
        for p in [channel, law] { p.target = self; p.action = #selector(mixerChanged) }
        stack.addArrangedSubview(label("Mixer", bold: true))
        let mixer = NSGridView(views: [[label("SQ IP address"), address], [label("MIDI channel"), channel], [label("NRPN fader law"), law]])
        mixer.rowSpacing = 6; mixer.column(at: 0).xPlacement = .trailing; mixer.rowAlignment = .firstBaseline
        stack.addArrangedSubview(mixer)
        stack.addArrangedSubview(label("The channel and fader law are on the SQ under Utility → General → MIDI.", small: true))

        stack.addArrangedSubview(label("Faders", bold: true))
        layerPicker.target = self; layerPicker.action = #selector(layerPicked)
        layerName.delegate = self
        layerName.widthAnchor.constraint(equalToConstant: 170).isActive = true
        let pick = NSStackView(views: [label("Layer"), layerPicker, label("Name"), layerName])
        stack.addArrangedSubview(pick)

        var rows: [[NSView]] = [[label("Strip"), label("Controls"), label("Display name"), label("Colour"), label("SELECT button")]]
        for i in 0..<MCU.strips {
            let s = NSPopUpButton(), n = NSTextField(), c = NSPopUpButton(), b = NSPopUpButton()
            s.addItem(withTitle: "Nothing"); s.lastItem?.representedObject = ""
            for ch in Channel.all { s.addItem(withTitle: ch.defaultName); s.lastItem?.representedObject = ch.id }
            c.addItems(withTitles: Layout.colours)
            b.addItem(withTitle: "Nothing"); b.lastItem?.representedObject = ""
            for bus in Bus.all { b.addItem(withTitle: "Sends to " + bus.master.defaultName); b.lastItem?.representedObject = bus.id }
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

        softKeys.target = self; softKeys.action = #selector(softKeysChanged)
        stack.addArrangedSubview(softKeys)
        stack.addArrangedSubview(label("Check what your SoftKeys do before turning this on: one that recalls a scene would do it from a SOLO button.", small: true))
        let reset = NSButton(title: "Restore Standard Layers…", target: self, action: #selector(restore))
        stack.addArrangedSubview(reset)
        return stack
    }

    private var layer: Int { max(layerPicker.indexOfSelectedItem, 0) }

    func refresh() {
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
        softKeys.state = bridge.layout.soloPressesSoftKeys ? .on : .off
    }

    private func refreshLayer() {
        let l = bridge.layout
        guard l.layers.indices.contains(layer) else { return }
        layerName.stringValue = l.layers[layer].name
        for i in 0..<MCU.strips {
            let c = l.channel(layer: layer, strip: i)
            strips[i].selectItem(at: max(strips[i].indexOfItem(withRepresentedObject: c?.id ?? ""), 0))
            names[i].stringValue = c.flatMap { l.labels[$0.id]?.name } ?? ""
            names[i].placeholderString = c?.defaultName ?? ""
            names[i].isEnabled = c != nil; colours[i].isEnabled = c != nil
            colours[i].selectItem(at: c.map { l.colour($0) } ?? 0)
            buses[i].selectItem(at: max(buses[i].indexOfItem(withRepresentedObject: l.bus(i)?.id ?? ""), 0))
        }
    }

    @objc private func mixerChanged() {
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
    @objc private func softKeysChanged() { bridge.layout.soloPressesSoftKeys = softKeys.state == .on }

    private func relabel(_ i: Int) {
        guard let c = bridge.layout.channel(layer: layer, strip: i) else { return }
        bridge.layout.labels[c.id] = .init(name: names[i].stringValue, colour: max(colours[i].indexOfSelectedItem, 0))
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
            let c = bridge.layout.channel(layer: layer, strip: i)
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
        var l = Layout.standard
        l.labels = bridge.layout.labels
        l.soloPressesSoftKeys = bridge.layout.soloPressesSoftKeys
        bridge.layout = l
        refresh()
    }
}
