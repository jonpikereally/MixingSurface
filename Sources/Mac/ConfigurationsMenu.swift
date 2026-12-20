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
        add("Export Current Configuration…", #selector(exportCurrent), tip: "Save a .json copy of the current setup anywhere on this Mac or in Dropbox")
        add("Load from File…", locked ? nil : #selector(openFile), tip: locked ? "Show Lock is on — unlock Show Lock to load a configuration." : "One from another Mac, or from a Raspberry Pi's settings page")
        // No tooltip on the submenu parent item: macOS places it over the top of the submenu.
        let partsItem = NSMenuItem(title: "Load Parts", action: nil, keyEquivalent: "")
        partsItem.isEnabled = !locked
        let partsMenu = NSMenu()
        let readable = saved.list.filter { $0.mixer != nil }
        for s in readable {
            guard let m = s.mixer else { continue }
            let item = NSMenuItem(title: s.name, action: locked ? nil : #selector(loadParts(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.name
            item.isEnabled = !locked
            item.toolTip = "Choose which parts of \(s.name) to load (\(m.name)\(s.address.isEmpty ? "" : " at \(s.address)"))"
            partsMenu.addItem(item)
        }
        if !readable.isEmpty { partsMenu.addItem(.separator()) }
        let fromFile = NSMenuItem(title: "From File…", action: locked ? nil : #selector(openFileParts), keyEquivalent: "")
        fromFile.target = self
        fromFile.isEnabled = !locked
        fromFile.toolTip = "Choose which parts to load from a configuration file"
        partsMenu.addItem(fromFile)
        partsItem.submenu = partsMenu
        menu.addItem(partsItem)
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

    @objc private func exportCurrent() {
        beforeUse()
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.message = "Export the current MixingSurface configuration"
        p.prompt = "Export"
        p.nameFieldStringValue = (saved.current ?? "MixingSurface-\(bridge.mixer.rawValue.uppercased())") + ".json"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        let c = bridge.configuration
        SafeFile.later({ try SafeFile.write(c.data, to: url) }) { [weak self] r in
            if case .failure(let e) = r { self?.finished(AppError(wrapping: e, as: .configurationNotSaved)) }
        }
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

    @objc private func loadParts(_ i: NSMenuItem) {
        guard !bridge.showLocked, let name = i.representedObject as? String,
              let s = saved.list.first(where: { $0.name == name }), let sourceMixer = s.mixer else { return }
        beforeUse()
        guard let parts = askParts(title: name, sourceMixer: sourceMixer) else { return }
        guard mayLeave(saved.leavesMixer(s, parts: parts), "Load parts of “\(name)”?", to: s.address) else { return }
        saved.load(name, parts: parts) { [weak self] in self?.finished($0) }
    }

    @objc private func openFileParts() {
        guard !bridge.showLocked else { return }
        beforeUse()
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = "Choose a MixingSurface configuration"
        p.prompt = "Choose Parts"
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
                    guard let parts = self.askParts(title: name, sourceMixer: c.mixer) else { return }
                    let leaves = parts.contains(.connection) && self.bridge.controller.mixerOnline && (c.mixer != self.bridge.mixer || address != self.bridge.mixerAddress)
                    guard self.mayLeave(leaves, "Load parts of “\(name)”?", to: address) else { return }
                    self.saved.open(data, named: name, parts: parts) { self.finished($0) }
                }
            }
        }
    }

    private func askParts(title: String, sourceMixer: MixerModel) -> Set<ConfigurationPart>? {
        let a = NSAlert()
        a.messageText = "Load parts of “\(title)”"
        let mixerNote = sourceMixer == bridge.mixer
            ? "\nApplies to your \(bridge.mixer.name) setup."
            : "\nSaved for \(sourceMixer.name). Without Mixer & connection, its \(bridge.mixer.name) settings are loaded into your current \(bridge.mixer.name) setup."
        a.informativeText = "Choose what to bring in. Everything else stays as it is now. Unsaved changes are kept as “Before last load”." + mixerNote
        let loadButton = a.addButton(withTitle: "Load")
        loadButton.isEnabled = false
        a.addButton(withTitle: "Cancel")

        let picker = PartsPicker()
        picker.loadButton = loadButton

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        for part in ConfigurationPart.allCases {
            let check = NSButton(checkboxWithTitle: part.title, target: picker, action: #selector(PartsPicker.changed))
            check.state = .off
            picker.checks.append((part, check))
            let detail = NSTextField(labelWithString: part.summary)
            detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byWordWrapping
            detail.maximumNumberOfLines = 0
            detail.preferredMaxLayoutWidth = 370
            let row = NSStackView(views: [check, detail])
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 1
            row.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            stack.addArrangedSubview(row)
        }

        let allButton = NSButton(title: "Select All", target: picker, action: #selector(PartsPicker.selectAll))
        allButton.controlSize = .small
        let noneButton = NSButton(title: "Select None", target: picker, action: #selector(PartsPicker.selectNone))
        noneButton.controlSize = .small
        let controls = NSStackView(views: [allButton, noneButton])
        controls.spacing = 8
        stack.addArrangedSubview(controls)

        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 390).isActive = true
        stack.layoutSubtreeIfNeeded()
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        a.accessoryView = stack

        NSApp.activate(ignoringOtherApps: true)
        let response = a.runModal()
        let chosen = picker.selected
        guard response == .alertFirstButtonReturn, !chosen.isEmpty else { return nil }
        return chosen
    }

    @objc private func showFolder() {
        let folder = saved.folder
        SafeFile.later({ try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }) { [weak self] r in
            if case .failure(let e) = r { self?.finished(AppError(.configurationNotSaved, e.localizedDescription)) } else { NSWorkspace.shared.open(folder) }
        }
    }
}

private final class PartsPicker: NSObject {
    var checks: [(ConfigurationPart, NSButton)] = []
    weak var loadButton: NSButton?

    @objc func changed() {
        loadButton?.isEnabled = checks.contains { $0.1.state == .on }
    }

    @objc func selectAll() {
        for (_, button) in checks { button.state = .on }
        changed()
    }

    @objc func selectNone() {
        for (_, button) in checks { button.state = .off }
        changed()
    }

    var selected: Set<ConfigurationPart> {
        Set(checks.filter { $0.1.state == .on }.map(\.0))
    }
}
