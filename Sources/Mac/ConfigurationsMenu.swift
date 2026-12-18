import AppKit
import UniformTypeIdentifiers

/// The Configurations menu: the saved ones, and saving, opening and finding them.
final class ConfigurationsMenu: NSObject, NSMenuDelegate {
    let saved: Configurations
    /// Just before what's set is saved or replaced, and once something is loaded.
    var beforeUse: () -> Void = {}, onUse: () -> Void = {}
    private let bridge: Bridge

    init(_ saved: Configurations, bridge: Bridge) { self.saved = saved; self.bridge = bridge }

    func refresh(_ done: @escaping () -> Void = {}) { saved.refresh(done) }

    func menu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        return m
    }
    /// Otherwise macOS would build the menu at every keyboard shortcut.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool { false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ t: String, _ a: Selector?, on: NSControl.StateValue = .off, _ what: String? = nil, tip: String? = nil) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: "")
            i.target = self; i.state = on; i.representedObject = what; i.toolTip = tip; i.isEnabled = a != nil
            menu.addItem(i)
        }
        let locked = bridge.showLocked
        if saved.list.isEmpty { add("None saved yet", nil) }
        for s in saved.list {
            let mine = s.name == saved.current
            add(s.name + (mine && saved.isChanged ? "  (changed since)" : ""), locked ? nil : #selector(load(_:)), on: !mine ? .off : saved.isChanged ? .mixed : .on, s.name,
                tip: locked ? "Show Lock is on — unlock Show Lock to load a configuration."
                : s.mixer.map { "Load this one: \($0.name)\(s.address.isEmpty ? "" : " at \(s.address)")" } ?? "This file can't be read.")
        }
        menu.addItem(.separator())
        add("Save Configuration…", #selector(save), tip: "The mixer, its address and options, and the layers, names and colours for both SQ and CQ")
        add("Load from File…", locked ? nil : #selector(openFile), tip: locked ? "Show Lock is on — unlock Show Lock to load a configuration." : "One from another Mac, or from a Raspberry Pi's settings page")
        add("Show in Finder", #selector(showFolder), tip: "To copy, rename or delete them")
    }

    @objc private func load(_ i: NSMenuItem) {
        guard !bridge.showLocked, let name = i.representedObject as? String, let s = saved.list.first(where: { $0.name == name }) else { return }
        beforeUse()
        guard mayLeave(saved.leavesMixer(s), "Load “\(name)”?", to: s.address) else { return }
        saved.load(name) { [weak self] in self?.finished($0) }
    }
    private func finished(_ e: AppError?) {
        if let e { ErrorReporter.log(e); outsideMainQueue { ErrorReporter.show(e) } } else { onUse() }
    }
    /// Only asks when the Extender would let go of a connected mixer.
    private func mayLeave(_ leaves: Bool, _ title: String, to address: String) -> Bool {
        guard leaves else { return true }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = "The Extender stops controlling the \(bridge.mixer.name) at \(bridge.mixerAddress) now\(address.isEmpty ? "" : ", and connects to \(address) instead"). The \(bridge.mixer.name)'s mix stays as it is."
        a.addButton(withTitle: "Load"); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    @objc private func save() {
        beforeUse()
        let a = NSAlert()
        a.messageText = "Save configuration"
        a.informativeText = "Saves the mixer, its address and options, and the layers, names and colours for both SQ and CQ. It never includes levels or anything else that's on the mixer."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = saved.current ?? ""
        field.placeholderString = "Name, such as the venue or the band"
        a.accessoryView = field
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn, let name = Configuration.name(field.stringValue) else { return }
        if saved.has(name) {
            let b = NSAlert()
            b.messageText = "Replace “\(name)”?"
            b.informativeText = "What was saved under that name is replaced with what's set now."
            b.addButton(withTitle: "Replace"); b.addButton(withTitle: "Cancel")
            guard b.runModal() == .alertFirstButtonReturn else { return }
        }
        saved.save(as: name) { [weak self] in self?.finished($0) }
    }

    @objc private func openFile() {
        guard !bridge.showLocked else { return }
        beforeUse()
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = "Choose a MixingSurface configuration"
        p.prompt = "Load"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        SafeFile.later({ () throws -> (Data, Configuration) in
            let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= Configuration.biggest else { throw AppError(.configurationUnreadable, "\(size) bytes is too big") }
            let d = try Data(contentsOf: url)
            return (d, try Configuration.read(d))
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .failure(let e): self.finished(AppError(wrapping: e, as: .configurationUnreadable))
            case .success(let (data, c)):
                outsideMainQueue {
                    let name = url.deletingPathExtension().lastPathComponent, address = c.setup(c.mixer).address
                    guard self.mayLeave(self.saved.leavesMixer(.init(name: name, mixer: c.mixer, address: address)), "Load “\(name)”?", to: address) else { return }
                    self.saved.open(data, named: name) { self.finished($0) }
                }
            }
        }
    }

    @objc private func showFolder() {
        let folder = saved.folder
        SafeFile.later({ try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }) { [weak self] r in
            if case .failure(let e) = r { self?.finished(AppError(.configurationNotSaved, e.localizedDescription)) } else { NSWorkspace.shared.open(folder) }
        }
    }
}
