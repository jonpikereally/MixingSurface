import AppKit

/// Live Monitor: decoded MIDI, Extender and native mixer traffic in real time,
/// with Simple/Advanced filtering, source and direction filters, search, pause,
/// and raw wire bytes on click.
final class LiveMonitorWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let name = "Live Monitor"

    private let bridge: Bridge
    private let onVisibilityChange: (Bool) -> Void

    private let mixerDot = NSView()
    private let mixerLabel = NSTextField(labelWithString: "")
    private let surfaceDot = NSView()
    private let surfaceLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private let pauseLinkButton = NSButton(title: Bridge.pauseTitle, target: nil, action: nil)
    private let showLockButton = NSButton(title: "Show Lock", target: nil, action: nil)

    private let modeControl = NSSegmentedControl(labels: ["Simple", "Advanced"], trackingMode: .selectOne, target: nil, action: nil)
    private let sourcePicker = NSPopUpButton()
    private let directionPicker = NSPopUpButton()
    private let searchField = NSSearchField()
    private let streamPauseButton = NSButton(title: "Pause", target: nil, action: nil)
    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)

    private let table = NSTableView()
    private let scroll = NSScrollView()

    private let rawLabel = NSTextField(labelWithString: "")
    private let copyRowButton = NSButton(title: "Copy Row", target: nil, action: nil)

    private var shown: [ActivityEvent] = []
    private var showAdvanced = false
    private var sourceFilter: ActivityEvent.Source?
    private var directionFilter: ActivityEvent.Direction?
    private var searchText = ""
    private var streamPaused = false
    private var bufferedWhilePaused = 0
    private var reloadPending = false
    private var statsTimer: Timer?

    init(bridge: Bridge, onVisibilityChange: @escaping (Bool) -> Void = { _ in }) {
        self.bridge = bridge
        self.onVisibilityChange = onVisibilityChange
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = Self.name
        w.minSize = NSSize(width: 680, height: 340)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1)
        // Follow the user across Spaces while open.
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        super.init(window: w)
        w.delegate = self
        w.contentView = build()
        refreshStatus()
        reloadNow(scrollToEnd: true)
    }
    required init?(coder: NSCoder) { nil }
    deinit { statsTimer?.invalidate() }

    private func build() -> NSView {
        let root = NSView()
        root.wantsLayer = true

        // MARK: Top status strip (two dots + rate + Pause Mixer / Show Lock)
        let statusBar = NSView()
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.wantsLayer = true
        statusBar.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.085, blue: 0.10, alpha: 1).cgColor

        for dot in [mixerDot, surfaceDot] {
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 4.5
            NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 9), dot.heightAnchor.constraint(equalToConstant: 9)])
        }
        for label in [mixerLabel, surfaceLabel] {
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = NSColor(white: 0.90, alpha: 1)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        statsLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        statsLabel.textColor = NSColor(white: 0.62, alpha: 1)
        statsLabel.alignment = .right

        pauseLinkButton.bezelStyle = .rounded
        pauseLinkButton.controlSize = .small
        pauseLinkButton.target = self
        pauseLinkButton.action = #selector(togglePauseMixer)

        showLockButton.bezelStyle = .rounded
        showLockButton.controlSize = .small
        showLockButton.setButtonType(.pushOnPushOff)
        showLockButton.target = self
        showLockButton.action = #selector(toggleShowLock)
        showLockButton.toolTip = Bridge.showLockNote

        let mixerRow = NSStackView(views: [mixerDot, mixerLabel])
        mixerRow.spacing = 6; mixerRow.alignment = .centerY
        let surfaceRow = NSStackView(views: [surfaceDot, surfaceLabel])
        surfaceRow.spacing = 6; surfaceRow.alignment = .centerY
        let leftDots = NSStackView(views: [mixerRow, surfaceRow])
        leftDots.orientation = .vertical; leftDots.alignment = .leading; leftDots.spacing = 3

        let rightControls = NSStackView(views: [statsLabel, pauseLinkButton, showLockButton])
        rightControls.spacing = 8; rightControls.alignment = .centerY

        let statusRow = NSStackView(views: [leftDots, NSView(), rightControls])
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        statusRow.alignment = .centerY
        statusRow.spacing = 10
        statusBar.addSubview(statusRow)
        NSLayoutConstraint.activate([
            statusRow.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 14),
            statusRow.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -14),
            statusRow.topAnchor.constraint(equalTo: statusBar.topAnchor, constant: 8),
            statusRow.bottomAnchor.constraint(equalTo: statusBar.bottomAnchor, constant: -8)
        ])

        // MARK: Filter toolbar
        let toolbar = NSView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1).cgColor

        modeControl.selectedSegment = 0
        modeControl.segmentStyle = .rounded
        modeControl.controlSize = .small
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.toolTip = "Simple hides periodic polling, unchanged replies and surface redraws; Advanced shows everything."

        sourcePicker.controlSize = .small
        sourcePicker.addItem(withTitle: "All Sources")
        for s in ActivityEvent.Source.allCases {
            sourcePicker.addItem(withTitle: s.title)
            sourcePicker.lastItem?.representedObject = s.rawValue
        }
        sourcePicker.target = self; sourcePicker.action = #selector(filterChanged)

        directionPicker.controlSize = .small
        directionPicker.addItem(withTitle: "All")
        directionPicker.addItem(withTitle: "TX"); directionPicker.lastItem?.representedObject = ActivityEvent.Direction.tx.rawValue
        directionPicker.addItem(withTitle: "RX"); directionPicker.lastItem?.representedObject = ActivityEvent.Direction.rx.rawValue
        directionPicker.addItem(withTitle: "Status"); directionPicker.lastItem?.representedObject = ActivityEvent.Direction.sys.rawValue
        directionPicker.target = self; directionPicker.action = #selector(filterChanged)

        searchField.controlSize = .small
        searchField.placeholderString = "Filter…"
        searchField.delegate = self
        searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true

        for b in [streamPauseButton, clearButton, copyButton] {
            b.bezelStyle = .rounded; b.controlSize = .small; b.target = self
        }
        streamPauseButton.action = #selector(toggleStreamPause)
        clearButton.action = #selector(clearLog)
        copyButton.action = #selector(copyVisible)

        let filterStack = NSStackView(views: [modeControl, sourcePicker, directionPicker, searchField, streamPauseButton, clearButton, copyButton])
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterStack.spacing = 8; filterStack.alignment = .centerY
        toolbar.addSubview(filterStack)
        NSLayoutConstraint.activate([
            filterStack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 14),
            filterStack.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -14),
            filterStack.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: 7),
            filterStack.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: -7)
        ])

        // MARK: Event table
        let cols: [(id: String, title: String, width: CGFloat, flex: Bool)] = [
            ("time", "Time", 68, false),
            ("dir", "Dir", 34, false),
            ("source", "Source", 70, false),
            ("text", "Event", 580, true)
        ]
        for c in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.id))
            col.title = c.title
            col.width = c.width
            col.minWidth = c.flex ? 200 : c.width
            col.resizingMask = c.flex ? .autoresizingMask : .userResizingMask
            table.addTableColumn(col)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = NSColor(srgbRed: 0.09, green: 0.095, blue: 0.11, alpha: 1)
        table.rowHeight = 20
        table.intercellSpacing = NSSize(width: 6, height: 1)
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        // MARK: Raw bytes inspector bar
        let inspector = NSView()
        inspector.translatesAutoresizingMaskIntoConstraints = false
        inspector.wantsLayer = true
        inspector.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.085, blue: 0.10, alpha: 1).cgColor

        rawLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        rawLabel.textColor = NSColor(white: 0.78, alpha: 1)
        rawLabel.isSelectable = true
        rawLabel.lineBreakMode = .byTruncatingTail
        rawLabel.maximumNumberOfLines = 2
        rawLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyRowButton.bezelStyle = .rounded
        copyRowButton.controlSize = .small
        copyRowButton.target = self
        copyRowButton.action = #selector(copySelectedRow)
        copyRowButton.isEnabled = false

        let rawStack = NSStackView(views: [rawLabel, copyRowButton])
        rawStack.translatesAutoresizingMaskIntoConstraints = false
        rawStack.spacing = 10; rawStack.alignment = .centerY
        inspector.addSubview(rawStack)
        NSLayoutConstraint.activate([
            rawStack.leadingAnchor.constraint(equalTo: inspector.leadingAnchor, constant: 14),
            rawStack.trailingAnchor.constraint(equalTo: inspector.trailingAnchor, constant: -14),
            rawStack.topAnchor.constraint(equalTo: inspector.topAnchor, constant: 8),
            rawStack.bottomAnchor.constraint(equalTo: inspector.bottomAnchor, constant: -8)
        ])

        let div1 = divider(), div2 = divider(), div3 = divider()
        for v in [statusBar, div1, toolbar, div2, scroll, div3, inspector] { root.addSubview(v) }
        NSLayoutConstraint.activate([
            statusBar.topAnchor.constraint(equalTo: root.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            div1.topAnchor.constraint(equalTo: statusBar.bottomAnchor),
            div1.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            div1.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            div1.heightAnchor.constraint(equalToConstant: 1),

            toolbar.topAnchor.constraint(equalTo: div1.bottomAnchor),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            div2.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            div2.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            div2.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            div2.heightAnchor.constraint(equalToConstant: 1),

            scroll.topAnchor.constraint(equalTo: div2.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: div3.topAnchor),

            div3.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            div3.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            div3.heightAnchor.constraint(equalToConstant: 1),
            div3.bottomAnchor.constraint(equalTo: inspector.topAnchor),

            inspector.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            inspector.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            inspector.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            inspector.heightAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])

        updateInspector()
        return root
    }

    private func divider() -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        return v
    }

    // MARK: Lifecycle

    func open() {
        onVisibilityChange(true)
        refreshStatus()
        reloadNow(scrollToEnd: !streamPaused)
        if statsTimer == nil {
            statsTimer = Timer.common(1.0) { [weak self] in self?.refreshStats() }
        }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ note: Notification) {
        statsTimer?.invalidate()
        statsTimer = nil
        onVisibilityChange(false)
    }

    // MARK: Live updates

    func record(_ event: ActivityEvent) {
        guard window?.isVisible == true else { return }
        if !showAdvanced && event.advanced { return }
        if streamPaused {
            if matches(event) {
                bufferedWhilePaused += 1
                streamPauseButton.title = "Resume (+\(bufferedWhilePaused))"
            }
            return
        }
        scheduleReload()
    }

    func cleared() {
        bufferedWhilePaused = 0
        if streamPaused { streamPauseButton.title = "Resume" }
        reloadNow(scrollToEnd: false)
    }

    func refreshStatus() {
        let c = bridge.controller
        if bridge.mixerPaused {
            mixerDot.layer?.backgroundColor = NSColor(srgbRed: 0.95, green: 0.72, blue: 0.22, alpha: 1).cgColor
            mixerLabel.stringValue = "\(bridge.mixer.name) paused" + (bridge.mixerAddress.isEmpty ? "" : " (\(bridge.mixerAddress))")
        } else if c.mixerOnline {
            mixerDot.layer?.backgroundColor = NSColor(srgbRed: 0.22, green: 0.82, blue: 0.42, alpha: 1).cgColor
            let scene = c.currentScene.map { " · Scene \($0)" } ?? ""
            mixerLabel.stringValue = "\(bridge.mixer.name) connected · \(bridge.mixerAddress) · \(c.law == .linear ? "Linear" : "Audio")\(scene)"
        } else {
            mixerDot.layer?.backgroundColor = NSColor(srgbRed: 0.88, green: 0.34, blue: 0.32, alpha: 1).cgColor
            mixerLabel.stringValue = bridge.mixerAddress.isEmpty ? "\(bridge.mixer.name) · no address set" : "\(bridge.mixer.name) · not connected (\(bridge.mixerAddress))"
        }

        let extText: String
        switch (bridge.extenderName, bridge.virtualSurfaceOpen) {
        case (let p?, true): extText = "\(p) + Virtual Surface"
        case (let p?, false): extText = p
        case (nil, true): extText = "Virtual Surface"
        case (nil, false): extText = "not connected"
        }
        surfaceDot.layer?.backgroundColor = (c.surfaceOnline
            ? NSColor(srgbRed: 0.22, green: 0.82, blue: 0.42, alpha: 1)
            : NSColor(white: 0.45, alpha: 1)).cgColor
        surfaceLabel.stringValue = "Extender: \(extText)"

        pauseLinkButton.title = bridge.mixerPaused ? Bridge.resumeTitle : Bridge.pauseTitle
        pauseLinkButton.isEnabled = bridge.mixerPaused || !bridge.showLocked
        pauseLinkButton.toolTip = !bridge.mixerPaused && bridge.showLocked
            ? "Show Lock is on — unlock Show Lock to pause the mixer link."
            : Bridge.pauseNote

        showLockButton.state = bridge.showLocked ? .on : .off
        showLockButton.title = bridge.showLocked ? "🔒 Show Lock" : "Show Lock"
        refreshStats()
    }

    private func refreshStats() {
        let rate = bridge.activity.rate()
        if let ago = bridge.activity.lastActivityText() {
            statsLabel.stringValue = "\(ago) · \(rate) msg/s"
        } else {
            statsLabel.stringValue = "\(rate) msg/s"
        }
    }

    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            guard !self.streamPaused else { return }
            self.reloadNow(scrollToEnd: self.isNearBottom())
        }
    }

    private func isNearBottom() -> Bool {
        let visible = scroll.contentView.documentVisibleRect
        let total = table.bounds.height
        return total <= visible.height || visible.maxY >= total - 36
    }

    private func matches(_ e: ActivityEvent) -> Bool {
        if let s = sourceFilter, e.source != s { return false }
        if let d = directionFilter, e.direction != d { return false }
        if !searchText.isEmpty {
            let q = searchText
            return e.text.localizedCaseInsensitiveContains(q)
                || e.raw.localizedCaseInsensitiveContains(q)
                || e.source.title.localizedCaseInsensitiveContains(q)
        }
        return true
    }

    private func reloadNow(scrollToEnd: Bool) {
        let selectedID = table.selectedRow >= 0 && table.selectedRow < shown.count ? shown[table.selectedRow].id : nil
        shown = bridge.activity.events(advanced: showAdvanced).filter(matches)
        table.reloadData()
        if let selectedID, let idx = shown.firstIndex(where: { $0.id == selectedID }) {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        } else if scrollToEnd, !shown.isEmpty {
            table.scrollRowToVisible(shown.count - 1)
        }
        updateInspector()
        refreshStats()
    }

    private func updateInspector() {
        let r = table.selectedRow
        guard r >= 0, r < shown.count else {
            rawLabel.stringValue = "Click any row to inspect raw bytes. Simple view hides polling and surface redraws."
            rawLabel.textColor = NSColor(white: 0.54, alpha: 1)
            copyRowButton.isEnabled = false
            return
        }
        let e = shown[r]
        let wire = e.raw.isEmpty ? "(no wire bytes)" : e.raw
        rawLabel.stringValue = "\(e.time) \(e.direction.label) \(e.source.title): \(e.text)\nRaw: \(wire)"
        rawLabel.textColor = NSColor(white: 0.88, alpha: 1)
        copyRowButton.isEnabled = true
    }

    // MARK: Actions

    @objc private func modeChanged() {
        showAdvanced = modeControl.selectedSegment == 1
        reloadNow(scrollToEnd: !streamPaused)
    }

    @objc private func filterChanged() {
        sourceFilter = (sourcePicker.selectedItem?.representedObject as? String).flatMap(ActivityEvent.Source.init(rawValue:))
        directionFilter = (directionPicker.selectedItem?.representedObject as? String).flatMap(ActivityEvent.Direction.init(rawValue:))
        reloadNow(scrollToEnd: !streamPaused)
    }

    func controlTextDidChange(_ note: Notification) {
        guard (note.object as? NSSearchField) === searchField else { return }
        searchText = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        reloadNow(scrollToEnd: !streamPaused)
    }

    @objc private func toggleStreamPause() {
        streamPaused.toggle()
        if streamPaused {
            bufferedWhilePaused = 0
            streamPauseButton.title = "Resume"
        } else {
            bufferedWhilePaused = 0
            streamPauseButton.title = "Pause"
            reloadNow(scrollToEnd: true)
        }
    }

    @objc private func clearLog() { bridge.activity.clear() }

    @objc private func copyVisible() {
        let text = shown.map(\.line).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let was = copyButton.title
        copyButton.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.copyButton.title = was }
    }

    @objc private func copySelectedRow() {
        let r = table.selectedRow
        guard r >= 0, r < shown.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(shown[r].line, forType: .string)
        let was = copyRowButton.title
        copyRowButton.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.copyRowButton.title = was }
    }

    @objc private func togglePauseMixer() {
        if !bridge.mixerPaused, bridge.showLocked { return }
        bridge.mixerPaused.toggle()
        refreshStatus()
    }

    @objc private func toggleShowLock() {
        bridge.showLocked.toggle()
        refreshStatus()
    }

    // MARK: NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < shown.count, let id = tableColumn?.identifier else { return nil }
        let e = shown[row]
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? makeCell(id)
        guard let tf = cell.textField else { return cell }
        let dim: CGFloat = e.advanced ? 0.62 : 1.0
        switch id.rawValue {
        case "time":
            tf.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            tf.textColor = NSColor(white: 0.58, alpha: dim)
            tf.stringValue = e.time
        case "dir":
            tf.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
            tf.stringValue = e.direction.label
            switch e.direction {
            case .tx: tf.textColor = NSColor(srgbRed: 0.45, green: 0.78, blue: 1.0, alpha: dim)
            case .rx: tf.textColor = NSColor(srgbRed: 0.40, green: 0.88, blue: 0.56, alpha: dim)
            case .sys: tf.textColor = NSColor(srgbRed: 0.96, green: 0.76, blue: 0.30, alpha: dim)
            }
        case "source":
            tf.font = .systemFont(ofSize: 11.5, weight: .medium)
            tf.textColor = NSColor(white: 0.72, alpha: dim)
            tf.stringValue = e.source.title
        default:
            tf.font = .systemFont(ofSize: 12, weight: .regular)
            tf.textColor = e.text.contains("without touch")
                ? NSColor(srgbRed: 1.0, green: 0.64, blue: 0.35, alpha: 1.0)
                : NSColor(white: 0.92, alpha: dim)
            tf.stringValue = e.text
        }
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let tf = NSTextField(labelWithString: "")
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.lineBreakMode = .byTruncatingTail
        cell.addSubview(tf)
        cell.textField = tf
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateInspector() }
}
