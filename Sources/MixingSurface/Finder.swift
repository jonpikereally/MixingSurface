import AppKit

/// A mixer that answered the search.
struct FoundMixer: Hashable {
    let model: MixerModel
    let name: String
    let address: String
    var title: String { "\(name)  (\(address))" }
}

/// Looks for mixers the way Allen & Heath's own apps do: it asks everyone on
/// the network ("SQ Find" or "CQ Find", UDP 51320) and each mixer of that kind
/// answers with its name. Asking changes nothing on a mixer, and doesn't use up
/// one of its app connections. Everything here runs on the main thread.
final class MixerFinder {
    static let port: UInt16 = 51320
    /// Packets get lost on Wi-Fi, so it asks three times.
    static let asks: [TimeInterval] = [0, 0.7, 1.4], patience: TimeInterval = 2.5

    private(set) var found: [FoundMixer] = []
    private(set) var searching = false
    private(set) var problem: AppError?
    var onChange: () -> Void = {}

    private let port: UInt16, targets: () -> [UInt32]
    private var sockets: [(model: MixerModel, fd: Int32, source: DispatchSourceRead)] = []
    private var heard: Set<FoundMixer> = []
    private var sent = false, sendError: Int32 = 0

    /// The tests ask a pretend mixer instead.
    init(port: UInt16 = MixerFinder.port, targets: @escaping () -> [UInt32] = MixerFinder.broadcasts) {
        self.port = port; self.targets = targets
    }
    deinit { for s in sockets { s.source.cancel() } }

    func search() {
        guard !searching else { return }
        searching = true; problem = nil; heard = []; sent = false; sendError = 0
        for m in MixerModel.allCases { listen(m) }
        for t in Self.asks { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.ask() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in self?.finish() }
        onChange()
    }

    /// One socket for each kind, so an answer says which kind of mixer it is.
    private func listen(_ m: MixerModel) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { sendError = errno; return }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.read(fd, m) }
        source.setCancelHandler { close(fd) }
        source.resume()
        sockets.append((m, fd, source))
    }

    private func ask() {
        guard searching else { return }
        for to in targets() {
            var a = sockaddr_in()
            a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian
            a.sin_addr.s_addr = to.bigEndian
            for s in sockets {
                let question = Array("\(s.model.name) Find".utf8)
                let n = withUnsafePointer(to: &a) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s.fd, question, question.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
                if n == question.count { sent = true } else { sendError = errno }
            }
        }
    }

    private func read(_ fd: Int32, _ m: MixerModel) {
        var b = [UInt8](repeating: 0, count: 512)
        for _ in 0..<50 {                               // no flood can hold up the faders
            var from = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &b, b.count, 0, $0, &size) }
            }
            guard n > 0 else { return }
            guard from.sin_port == port.bigEndian, let name = Self.name(b.prefix(n)) else { continue }
            let new = FoundMixer(model: m, name: name, address: Self.text(UInt32(bigEndian: from.sin_addr.s_addr)))
            guard heard.insert(new).inserted else { continue }
            found = Self.sorted(found.filter { $0.model != m || $0.address != new.address } + [new])
            onChange()
        }
    }

    private func finish() {
        for s in sockets { s.source.cancel() }
        sockets = []
        searching = false
        found = Self.sorted(Array(heard))               // drops any that have gone
        if !sent {
            problem = AppError(.searchFailed, sendError == 0 ? "This Mac isn't on a network that can be searched" : String(cString: strerror(sendError)))
        }
        onChange()
    }

    static func sorted(_ m: [FoundMixer]) -> [FoundMixer] {
        m.sorted { ($0.name.lowercased(), $0.address) < ($1.name.lowercased(), $1.address) }
    }

    /// The answer is the mixer's name, ending in a zero.
    static func name<B: Sequence>(_ b: B) -> String? where B.Element == UInt8 {
        let s = String(decoding: b.prefix { $0 != 0 }, as: UTF8.self)
            .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
        return String(s.prefix(40)).nonEmpty
    }

    static func text(_ a: UInt32) -> String { [24, 16, 8, 0].map { String(a >> UInt32($0) & 0xFF) }.joined(separator: ".") }

    /// The "everyone" address of each network this Mac is on.
    static func broadcasts() -> [UInt32] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var all: Set<UInt32> = []
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap({ $0?.pointee }) {
            let flags = Int32(i.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_BROADCAST != 0, flags & IFF_LOOPBACK == 0,
                  let a = i.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET), let m = i.ifa_netmask else { continue }
            func number(_ p: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            }
            if let b = broadcast(number(a), mask: number(m)) { all.insert(b) }
        }
        return all.sorted()
    }
    static func broadcast(_ a: UInt32, mask: UInt32) -> UInt32? { mask == 0 || mask >= 0xFFFF_FFFE ? nil : a | ~mask }
}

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
        if let o = others.first { r.append(.note("\(others.count == 1 ? o.name : "\(others.count) mixers") also found: choose \(o.model.name) under Format")) }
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
        if address != bridge.mixerAddress { bridge.mixerAddress = address } else if !bridge.controller.mixerOnline { bridge.reconnect() }
        onPick()
    }

    @objc func enterAddress() {
        let alert = NSAlert()
        alert.messageText = "Enter the \(bridge.mixer.name)'s address"
        alert.informativeText = "It's on the mixer's network settings screen: four numbers with dots. Not \(bridge.mixer == .sq ? "an SQ" : "a CQ")? Change Format first."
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
