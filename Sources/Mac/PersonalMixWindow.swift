import AppKit
import CoreImage

/// Native AppKit settings window for the SQ4U-style Personal Mix web server on Mac.
/// Configures port/enable toggle, QR code URL, hard max-dB cap, permissions,
/// and per-Aux enable/name/PIN settings.
final class PersonalMixWindow: NSWindowController {
    private let bridge: Bridge
    private let getPort: () -> UInt16
    private let onServerToggle: () -> Void

    private let bannerLabel = NSTextField(wrappingLabelWithString: "")
    private let enableCheck = NSButton(checkboxWithTitle: "Enable Personal Mix for band phones", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let urlLabel = NSTextField(labelWithString: "")
    private let qrImageView = NSImageView()
    private let copyBtn = NSButton(title: "Copy URL", target: nil, action: nil)
    private let openBtn = NSButton(title: "Open in Browser", target: nil, action: nil)
    private let maxDBPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let masterCheck = NSButton(checkboxWithTitle: "Allow performers to adjust their Aux master", target: nil, action: nil)
    private let panCheck = NSButton(checkboxWithTitle: "Allow stereo send pan (on linked stereo Auxes)", target: nil, action: nil)
    private let muteCheck = NSButton(checkboxWithTitle: "Allow send mutes", target: nil, action: nil)
    private let subCheck = NSButton(checkboxWithTitle: "Include subgroups", target: nil, action: nil)
    private let fxrCheck = NSButton(checkboxWithTitle: "Include FX returns", target: nil, action: nil)
    private let channelModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let auxStack = NSStackView()
    private var lastURL = ""
    private var lastAuxSignature = ""
    private var timer: Timer?

    private static let maxDBChoices: [(Double, String)] = [
        (-6, "-6 dB"), (-3, "-3 dB"), (0, "0 dB (recommended)"), (3, "+3 dB"), (6, "+6 dB"), (10, "+10 dB (no cap)")
    ]
    private static let channelModes: [(String, String)] = [
        ("auto", "Auto (named or active)"), ("first32", "First 32 inputs"), ("first64", "First 64 inputs"), ("all", "All 128 inputs")
    ]

    init(bridge: Bridge, getPort: @escaping () -> UInt16, onServerToggle: @escaping () -> Void) {
        self.bridge = bridge
        self.getPort = getPort
        self.onServerToggle = onServerToggle
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 640),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Personal Mix (Phones)"
        w.minSize = NSSize(width: 500, height: 520)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        buildUI(in: w)
        refresh()
    }

    required init?(coder: NSCoder) { return nil }

    deinit { timer?.invalidate() }

    func open() {
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.common(2.0) { [weak self] in
            guard let self, self.window?.isVisible == true else { return }
            self.refresh()
        }
    }

    private func buildUI(in w: NSWindow) {
        let root = NSView(frame: w.contentLayoutRect)
        w.contentView = root

        let outer = NSStackView()
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.translatesAutoresizingMaskIntoConstraints = false
        outer.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        root.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: root.topAnchor),
            outer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            outer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            outer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        bannerLabel.textColor = .systemOrange
        bannerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        bannerLabel.stringValue = "Personal Mix is designed for Violet Audio dMix 128. Switch Format to dMix 128 to connect band phones."
        outer.addArrangedSubview(bannerLabel)

        enableCheck.target = self; enableCheck.action = #selector(toggleEnabled)
        outer.addArrangedSubview(enableCheck)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        outer.addArrangedSubview(statusLabel)

        // Share box (QR + URL + buttons)
        let shareRow = NSStackView()
        shareRow.orientation = .horizontal
        shareRow.alignment = .centerY
        shareRow.spacing = 14

        qrImageView.imageScaling = .scaleProportionallyUpOrDown
        qrImageView.wantsLayer = true
        qrImageView.layer?.backgroundColor = NSColor.white.cgColor
        qrImageView.layer?.cornerRadius = 8
        qrImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            qrImageView.widthAnchor.constraint(equalToConstant: 120),
            qrImageView.heightAnchor.constraint(equalToConstant: 120),
        ])
        shareRow.addArrangedSubview(qrImageView)

        let urlCol = NSStackView()
        urlCol.orientation = .vertical
        urlCol.alignment = .leading
        urlCol.spacing = 6
        let urlHint = NSTextField(labelWithString: "Band phones scan this QR code or open:")
        urlHint.font = .systemFont(ofSize: 12)
        urlHint.textColor = .secondaryLabelColor
        urlLabel.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        urlLabel.isSelectable = true
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        copyBtn.target = self; copyBtn.action = #selector(copyURL)
        openBtn.target = self; openBtn.action = #selector(openInBrowser)
        btnRow.addArrangedSubview(copyBtn)
        btnRow.addArrangedSubview(openBtn)
        urlCol.addArrangedSubview(urlHint)
        urlCol.addArrangedSubview(urlLabel)
        urlCol.addArrangedSubview(btnRow)
        shareRow.addArrangedSubview(urlCol)
        outer.addArrangedSubview(shareRow)

        let sep1 = NSBox(); sep1.boxType = .separator
        sep1.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -36).isActive = true
        outer.addArrangedSubview(sep1)

        // Controls
        let capRow = NSStackView()
        capRow.orientation = .horizontal
        capRow.spacing = 8
        capRow.addArrangedSubview(NSTextField(labelWithString: "Hard max level cap:"))
        for (_, label) in Self.maxDBChoices { maxDBPopup.addItem(withTitle: label) }
        maxDBPopup.target = self; maxDBPopup.action = #selector(maxDBChanged)
        capRow.addArrangedSubview(maxDBPopup)
        outer.addArrangedSubview(capRow)

        let chRow = NSStackView()
        chRow.orientation = .horizontal
        chRow.spacing = 8
        chRow.addArrangedSubview(NSTextField(labelWithString: "Channels shown:"))
        for (_, label) in Self.channelModes { channelModePopup.addItem(withTitle: label) }
        channelModePopup.target = self; channelModePopup.action = #selector(channelModeChanged)
        chRow.addArrangedSubview(channelModePopup)
        outer.addArrangedSubview(chRow)

        for (cb, sel) in [(masterCheck, #selector(toggleMaster)), (panCheck, #selector(togglePan)),
                          (muteCheck, #selector(toggleMute)), (subCheck, #selector(toggleSub)),
                          (fxrCheck, #selector(toggleFXR))] {
            cb.target = self; cb.action = sel
            outer.addArrangedSubview(cb)
        }

        let auxTitle = NSTextField(labelWithString: "Per-Aux mixes and PINs:")
        auxTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        outer.addArrangedSubview(auxTitle)

        auxStack.orientation = .vertical
        auxStack.alignment = .leading
        auxStack.spacing = 6
        auxStack.translatesAutoresizingMaskIntoConstraints = false

        let clip = NSClipView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.contentView = clip
        scroll.documentView = auxStack
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            auxStack.widthAnchor.constraint(equalTo: clip.widthAnchor, constant: -16),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
        ])
        outer.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -36).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    func refresh() {
        let st = bridge.personalMix.engineerState(serverPort: getPort())
        bannerLabel.isHidden = st.isDMix
        enableCheck.state = st.enabled ? .on : .off
        if !st.enabled {
            statusLabel.stringValue = "Server is stopped. Enable to let band phones connect."
        } else if !st.isDMix {
            statusLabel.stringValue = "Listening on port \(st.port) (waiting for Violet Audio dMix 128)."
        } else {
            let mixState = st.online ? "Connected to dMix 128" : "Connecting to dMix 128…"
            statusLabel.stringValue = "\(mixState) · \(st.activePhones) phone\(st.activePhones == 1 ? "" : "s") active"
        }

        urlLabel.stringValue = st.primaryURL
        copyBtn.isEnabled = st.enabled
        openBtn.isEnabled = st.enabled
        if st.primaryURL != lastURL {
            lastURL = st.primaryURL
            qrImageView.image = Self.makeQR(st.primaryURL, size: 120)
        }
        if let idx = Self.maxDBChoices.firstIndex(where: { abs($0.0 - st.maxLevelDB) < 0.5 }) {
            maxDBPopup.selectItem(at: idx)
        }
        if let idx = Self.channelModes.firstIndex(where: { $0.0 == st.channelMode }) {
            channelModePopup.selectItem(at: idx)
        }
        masterCheck.state = st.allowMaster ? .on : .off
        panCheck.state = st.allowPan ? .on : .off
        muteCheck.state = st.allowMute ? .on : .off
        subCheck.state = st.includeSubgroups ? .on : .off
        fxrCheck.state = st.includeFXReturns ? .on : .off

        let sig = st.auxes.map { "\($0.index):\($0.enabled):\($0.label):\($0.stereo):\($0.hasPin)" }.joined(separator: "|")
        if sig != lastAuxSignature {
            lastAuxSignature = sig
            rebuildAuxRows(st.auxes)
        }
    }

    private func rebuildAuxRows(_ auxes: [PersonalMix.AuxSummary]) {
        for v in auxStack.arrangedSubviews { auxStack.removeArrangedSubview(v); v.removeFromSuperview() }
        for a in auxes {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)

            let cb = NSButton(checkboxWithTitle: a.stereo ? "Aux \(a.number)–\(a.pairNumber ?? (a.number + 1)) (Stereo)" : "Aux \(a.number) (Mono)", target: self, action: #selector(toggleAux(_:)))
            cb.tag = a.index
            cb.state = a.enabled ? .on : .off
            cb.widthAnchor.constraint(equalToConstant: 145).isActive = true
            row.addArrangedSubview(cb)

            let tf = NSTextField(string: a.customName)
            tf.placeholderString = a.mixerName.isEmpty ? a.label : a.mixerName
            tf.tag = a.index
            tf.target = self; tf.action = #selector(renameAux(_:))
            tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(tf)

            let pinBtn = NSButton(title: a.hasPin ? "PIN ✓" : "Set PIN", target: self, action: #selector(editAuxPin(_:)))
            pinBtn.tag = a.index
            pinBtn.widthAnchor.constraint(equalToConstant: 78).isActive = true
            row.addArrangedSubview(pinBtn)

            auxStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: auxStack.widthAnchor).isActive = true
        }
    }

    private static func makeQR(_ text: String, size: CGFloat) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("L", forKey: "inputCorrectionLevel")
        guard let ci = filter.outputImage else { return nil }
        let scale = max(1, (size * 2) / max(ci.extent.width, 1))
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    @objc private func toggleEnabled() {
        bridge.personalMix.setEnabled(enableCheck.state == .on)
        onServerToggle()
        refresh()
    }
    @objc private func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlLabel.stringValue, forType: .string)
    }
    @objc private func openInBrowser() {
        if let u = URL(string: urlLabel.stringValue) { NSWorkspace.shared.open(u) }
    }
    @objc private func maxDBChanged() {
        let idx = maxDBPopup.indexOfSelectedItem
        guard Self.maxDBChoices.indices.contains(idx) else { return }
        bridge.personalMix.setMaxLevelDB(Self.maxDBChoices[idx].0)
        refresh()
    }
    @objc private func channelModeChanged() {
        let idx = channelModePopup.indexOfSelectedItem
        guard Self.channelModes.indices.contains(idx) else { return }
        bridge.personalMix.setChannelMode(Self.channelModes[idx].0)
        refresh()
    }
    @objc private func toggleMaster() { bridge.personalMix.setOption("allowMaster", masterCheck.state == .on) }
    @objc private func togglePan() { bridge.personalMix.setOption("allowPan", panCheck.state == .on) }
    @objc private func toggleMute() { bridge.personalMix.setOption("allowMute", muteCheck.state == .on) }
    @objc private func toggleSub() { bridge.personalMix.setOption("includeSubgroups", subCheck.state == .on) }
    @objc private func toggleFXR() { bridge.personalMix.setOption("includeFXReturns", fxrCheck.state == .on) }
    @objc private func toggleAux(_ s: NSButton) {
        bridge.personalMix.setAuxEnabled(s.tag, s.state == .on)
        refresh()
    }
    @objc private func renameAux(_ s: NSTextField) {
        bridge.personalMix.setAuxCustomName(s.tag, s.stringValue)
        refresh()
    }
    @objc private func editAuxPin(_ s: NSButton) {
        let idx = s.tag
        let ac = bridge.personalMix.config.auxConfig(idx)
        let alert = NSAlert()
        alert.messageText = "PIN for Aux \(idx + 1)"
        alert.informativeText = ac.hasPin ? "Enter a new PIN, or leave blank and click Save to clear the PIN." : "Enter a numeric PIN performers will type to unlock Aux \(idx + 1)."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "PIN"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        bridge.personalMix.setAuxPin(idx, field.stringValue)
        refresh()
    }
}
