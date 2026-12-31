import AppKit

/// The Mixer menu: the mixers of the chosen format that are on the network, and
/// a way to type an address. Opening it starts a search, and it fills in as
/// they answer.
final class MixerPicker: NSObject, NSMenuDelegate {
    enum Row: Equatable {
        case mixer(FoundMixer, current: Bool), typed(String, missing: Bool), note(String), problem, line, enter
    }

    let finder: MixerFinder
    var onPick: () -> Void = {}
    private let bridge: Bridge
    private let open = NSHashTable<NSMenu>.weakObjects()
    private var shown: [Row] = []

    init(bridge: Bridge, finder: MixerFinder = MixerFinder()) {
        self.bridge = bridge; self.finder = finder
        super.init()
        finder.onChange = { [weak self] in self?.update() }
    }

    func menu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        return m
    }

    static func rows(_ format: MixerModel, address: String, found: [FoundMixer], searching: Bool, problem: Bool) -> [Row] {
        let mine = found.filter { $0.model == format }, others = found.filter { $0.model != format }
        var r: [Row] = mine.map { .mixer($0, current: $0.address == address) }
        if !address.isEmpty, !mine.contains(where: { $0.address == address }) { r.append(.typed(address, missing: !searching && !problem)) }
        if problem { r.append(.problem) }
        else if searching { r.append(.note("Searching…")) }
        else if mine.isEmpty { r.append(.note("No \(format.name) found on this network")) }
        if let o = others.first {
            let names = Array(Set(others.map(\.model.name))).sorted().joined(separator: " or ")
            r.append(.note("\(others.count == 1 ? o.name : "\(others.count) mixers") also found: choose \(names) under Format"))
        }
        return r + [.line, .enter]
    }
    private var rows: [Row] {
        Self.rows(bridge.mixer, address: bridge.mixerAddress, found: finder.found, searching: finder.searching, problem: finder.problem != nil)
    }

    /// Filled as if the search had started, because a menu mustn't change while it's opening.
    func menuNeedsUpdate(_ menu: NSMenu) {
        shown = Self.rows(bridge.mixer, address: bridge.mixerAddress, found: finder.found, searching: true, problem: false)
        fill(menu)
    }
    func menuWillOpen(_ menu: NSMenu) { open.add(menu); finder.search() }
    func menuDidClose(_ menu: NSMenu) { open.remove(menu) }
    /// Otherwise macOS would build the menu at every keyboard shortcut.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool { false }

    private func update() {
        guard rows != shown else { return }
        shown = rows
        for m in open.allObjects { fill(m) }
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ t: String, _ a: Selector?, on: Bool = false, _ what: Any? = nil, tip: String? = nil) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off; i.representedObject = what; i.toolTip = tip; i.isEnabled = a != nil
            menu.addItem(i)
        }
        for r in shown {
            switch r {
            case .mixer(let m, let current): add(m.title, #selector(pick(_:)), on: current, m)
            case .typed(let a, let missing): add(a + (missing ? "  (didn't answer the search)" : ""), #selector(pickTyped), on: true)
            case .note(let t): add(t, nil)
            case .problem: add("⚠️ Problem \(ErrorCode.searchFailed.rawValue) — click for details", #selector(showProblem), tip: "\(ErrorCode.searchFailed.summary)\n\(ErrorReporter.hover)")
            case .line: menu.addItem(.separator())
            case .enter: add("Enter Address…", #selector(enterAddress))
            }
        }
    }

    @objc private func pick(_ i: NSMenuItem) {
        // The format could have changed since the menu was filled.
        guard let m = i.representedObject as? FoundMixer, m.model == bridge.mixer else { return }
        use(m.address)
    }
    @objc private func pickTyped() { use(bridge.mixerAddress) }
    @objc private func showProblem() { if let p = finder.problem { ErrorReporter.log(p); ErrorReporter.show(p) } }

    /// Choosing the current mixer again reconnects if it isn't connected.
    func use(_ address: String) {
        guard !bridge.showLocked else { return }
        if address != bridge.mixerAddress { bridge.mixerAddress = address } else if !bridge.controller.mixerOnline { bridge.reconnect() }
        onPick()
    }

    @objc func enterAddress() {
        guard !bridge.showLocked else { return }
        let alert = NSAlert()
        alert.messageText = "Enter the \(bridge.mixer.name)'s address"
        let thisMixer: String = {
            switch bridge.mixer {
            case .sq: return "an SQ"
            case .cq: return "a CQ"
            case .dmix: return "a dMix 128"
            }
        }()
        alert.informativeText = "It's on the mixer's network settings screen: four numbers with dots. Not \(thisMixer)? Change Format first."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = bridge.mixerAddress
        field.placeholderString = "192.168.1.60"
        alert.accessoryView = field
        alert.addButton(withTitle: "Connect"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        guard MixerLink.isAddress(typed) else { ErrorReporter.show(AppError(.badAddress, typed)); return }
        use(typed)
    }
}
