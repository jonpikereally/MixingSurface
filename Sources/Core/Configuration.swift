import Foundation

/// Individual aspects of a saved configuration that can be loaded on their own.
enum ConfigurationPart: String, CaseIterable, Codable, Hashable {
    case connection
    case layers
    case buses
    case labels
    case jobs
    case pages
    case options

    static let all = Set(allCases)

    var title: String {
        switch self {
        case .connection: return "Mixer & connection"
        case .layers: return "Layers"
        case .buses: return "Sends buses"
        case .labels: return "Channel names & colours"
        case .jobs: return "Buttons and knobs"
        case .pages: return "Channel pages"
        case .options: return "Options"
        }
    }

    var summary: String {
        switch self {
        case .connection: return "Format (SQ, SQ-Rack, CQ or dMix 128), IP address, MIDI channel and fader law"
        case .layers: return "All 8 layers, Keep Master LR on strip 8 and Use SQ Layers"
        case .buses: return "Which sends bus each strip controls"
        case .labels: return "Typed display names and strip colours"
        case .jobs: return "What pressing and holding SELECT, knobs and REC do"
        case .pages: return "Knob assignments when a channel is open (inputs, auxes and LR)"
        case .options: return "Read mixer names, meters and SOLO → SoftKeys"
        }
    }
}

/// The whole setup, to save under a name and go back to: which mixer, its
/// address and options, and the layers, names and colours for both kinds. The
/// same file works on a Mac and a Raspberry Pi. What belongs to the computer
/// stays out of it: the Extender port, where the app shows, the update source.
struct Configuration: Codable, Equatable {
    struct Setup: Codable, Equatable {
        var address: String
        var faderLaw: FaderLaw?             // nil: automatic
        var readsNames, showsMeters: Bool
        var layout: Layout
    }
    var mixer: MixerModel
    var midiChannel: Int                    // the SQ's
    var sqRack: Bool?                       // the SQ is an SQ-Rack. Left out when it isn't, as in older files
    var sq, cq: Setup
    var dmix: Setup?
    private var format = 1

    static func defaultDMixSetup() -> Setup {
        .init(address: "", faderLaw: nil, readsNames: true, showsMeters: true, layout: .standard(.dmix))
    }

    init(mixer: MixerModel, midiChannel: Int, sqRack: Bool? = nil, sq: Setup, cq: Setup, dmix: Setup? = nil) {
        self.mixer = mixer; self.midiChannel = midiChannel; self.sqRack = sqRack; self.sq = sq; self.cq = cq; self.dmix = dmix
    }
    func setup(_ m: MixerModel) -> Setup {
        switch m {
        case .sq: return sq
        case .cq: return cq
        case .dmix: return dmix ?? Self.defaultDMixSetup()
        }
    }

    /// Returns a copy of `self` with only `parts` copied from `source`.
    /// A full load replaces both SQ and CQ; a partial load merges only into the
    /// target mixer (`source.mixer` when `.connection` is selected, else `self.mixer`).
    func applying(_ parts: Set<ConfigurationPart>, from source: Configuration) -> Configuration {
        let src = source.tidied
        if parts == ConfigurationPart.all { return src }
        if parts.isEmpty { return self }
        var out = self
        let target: MixerModel = parts.contains(.connection) ? src.mixer : out.mixer
        if parts.contains(.connection) {
            out.mixer = src.mixer
            if target == .sq {
                out.midiChannel = src.midiChannel
                out.sqRack = src.sqRack
            }
        }
        let incoming = src.setup(target)
        var dst = out.setup(target)
        if parts.contains(.connection) {
            dst.address = incoming.address
            dst.faderLaw = incoming.faderLaw
        }
        if parts.contains(.layers) {
            dst.layout.layers = incoming.layout.layers
            dst.layout.keepLROnStrip8 = incoming.layout.keepLROnStrip8
            dst.layout.followsMixer = incoming.layout.followsMixer
        }
        if parts.contains(.buses) {
            dst.layout.buses = incoming.layout.buses
        }
        if parts.contains(.labels) {
            dst.layout.labels = incoming.layout.labels
        }
        if parts.contains(.jobs) {
            dst.layout.jobs = incoming.layout.jobs
        }
        if parts.contains(.pages) {
            dst.layout.pages = incoming.layout.pages
        }
        if parts.contains(.options) {
            dst.readsNames = incoming.readsNames
            dst.showsMeters = incoming.showsMeters
            dst.layout.soloPressesSoftKeys = incoming.layout.soloPressesSoftKeys
        }
        switch target {
        case .sq: out.sq = dst
        case .cq: out.cq = dst
        case .dmix: out.dmix = dst
        }
        return out.tidied
    }

    static let biggest = 1 << 20

    /// Checked and tidied, because the file could come from anywhere.
    static func read(_ d: Data) throws -> Configuration {
        struct Format: Decodable { let format: Int }
        guard d.count <= biggest else { throw AppError(.configurationUnreadable, "\(d.count) bytes is too big") }
        do {
            let f = try JSONDecoder().decode(Format.self, from: d).format
            guard f == 1 else { throw AppError(.configurationUnreadable, "made by a newer version (format \(f))") }
            let c = try JSONDecoder().decode(Configuration.self, from: d)
            guard (1...16).contains(c.midiChannel) else { throw AppError(.configurationUnreadable, "MIDI channel \(c.midiChannel)") }
            return c.tidied
        } catch let e as AppError { throw e } catch { throw AppError(.configurationUnreadable, "\(error)".clean(300)) }
    }
    var tidied: Configuration {
        var c = self
        c.sq.tidy(.sq)
        c.cq.tidy(.cq)
        if var d = c.dmix { d.tidy(.dmix); c.dmix = d }
        return c
    }
    var data: Data {
        get throws {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try e.encode(self)
        }
    }

    /// What was typed, as something that can be a file's name. Nil if nothing's left.
    /// A Mac takes é apart in file names, so it's always put back together.
    static func name(_ typed: String) -> String? {
        let s = String(typed.map { "/\\:".contains($0) ? "-" : $0 }).clean(60)
        return String(s.drop { $0 == "." || $0 == " " }).precomposedStringWithCanonicalMapping.nonEmpty
    }
}

private extension Configuration.Setup {
    mutating func tidy(_ m: MixerModel) {
        address = address.clean(60)
        layout = layout.repaired(for: m)
        for i in layout.layers.indices { layout.layers[i].name = layout.layers[i].name.clean(40) }
        layout.labels = layout.labels.filter { m.channel($0.key) != nil }.mapValues {
            .init(name: $0.name.clean(40), colour: $0.colour.flatMap { Layout.colours.indices.contains($0) ? $0 : nil })
        }
    }
}

extension String {
    /// Without line breaks or anything invisible, and not endless.
    func clean(_ most: Int) -> String {
        String(components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces).prefix(most)).trimmingCharacters(in: .whitespaces)
    }
}

/// The saved configurations: a folder of files. Main thread, but the disk is
/// only touched off it, so each job says when it's done and what went wrong.
final class Configurations {
    /// `mixer` is nil if the file can't be read.
    struct Saved: Equatable { let name: String, mixer: MixerModel?, address: String }
    typealias Done = (AppError?) -> Void

    /// What was set just before another one was loaded, if it wasn't saved.
    static let before = "Before last load"

    private(set) var list: [Saved] = []
    var onChange: () -> Void = {}
    let folder: URL
    private let bridge: Bridge
    private var copy: Configuration?        // what's in the current one's file

    init(_ bridge: Bridge, folder: URL = Platform.data.appendingPathComponent("Configurations", isDirectory: true)) {
        self.bridge = bridge; self.folder = folder
    }

    /// The one last saved or loaded, while its file is there.
    var current: String? { copy == nil ? nil : bridge.settings.string(forKey: "configuration").flatMap { n in list.contains { $0.name == n } ? n : nil } }
    /// Something was changed since.
    var isChanged: Bool { current != nil && copy != bridge.configuration }
    /// Loading it makes the Extender leave the mixer it's controlling now.
    func leavesMixer(_ s: Saved) -> Bool {
        bridge.controller.mixerOnline && s.mixer != nil && (s.mixer != bridge.mixer || s.address != bridge.mixerAddress)
    }
    func leavesMixer(_ s: Saved, parts: Set<ConfigurationPart>) -> Bool {
        parts.contains(.connection) && leavesMixer(s)
    }
    func has(_ name: String) -> Bool { list.contains { $0.name.lowercased() == name.lowercased() } }

    /// Looks in the folder again: files can be added and renamed there.
    func refresh(_ done: @escaping () -> Void = {}) {
        let folder = folder, was = bridge.settings.string(forKey: "configuration")
        SafeFile.later({ (Self.all(folder), was.flatMap { try? Self.read($0, folder) }) }) { [weak self] r in
            if let self, case .success(let (list, copy)) = r {
                let before = (self.list, self.current)
                self.list = list
                if was == self.bridge.settings.string(forKey: "configuration") { self.copy = copy }
                if before != (self.list, self.current) { self.onChange() }
            }
            done()
        }
    }

    func save(as typed: String, _ done: @escaping Done) {
        guard let wanted = Configuration.name(typed) else { return done(AppError(.configurationNotSaved, "it needs a name")) }
        let c = bridge.configuration, folder = folder
        let name = list.first { $0.name.lowercased() == wanted.lowercased() }?.name ?? wanted       // one file, however it's typed
        work(.configurationNotSaved, done) {
            try Self.write(c, name, folder)
            return (c, name)
        }
    }

    func load(_ name: String, parts: Set<ConfigurationPart> = ConfigurationPart.all, _ done: @escaping Done) {
        guard !parts.isEmpty else { return done(nil) }
        let full = parts == ConfigurationPart.all
        let currentConfig = bridge.configuration
        let now = current == nil || isChanged ? currentConfig : nil, folder = folder
        work(.configurationUnreadable, use: true, remember: full, done) {
            let loaded = try Self.read(name, folder)
            let target = full ? loaded : currentConfig.applying(parts, from: loaded)
            if let now, now != target {              // loading must never be what loses a setup
                do { try Self.write(now, Self.before, folder) } catch { throw AppError(.configurationNotSaved, "\(Self.before): \(Self.why(error))") }
            }
            return (target, name)
        }
    }

    /// A file from somewhere else: kept beside the others on a full load, then loaded.
    /// A partial load merges only the selected parts without adding the file to the folder.
    func open(_ data: Data, named typed: String, parts: Set<ConfigurationPart> = ConfigurationPart.all, _ done: @escaping Done) {
        guard !parts.isEmpty else { return done(nil) }
        let folder = folder
        if parts != ConfigurationPart.all {
            let currentConfig = bridge.configuration
            let now = current == nil || isChanged ? currentConfig : nil
            work(.configurationUnreadable, use: true, remember: false, done) {
                let loaded = try Configuration.read(data)
                let target = currentConfig.applying(parts, from: loaded)
                if let now, now != target {
                    do { try Self.write(now, Self.before, folder) } catch { throw AppError(.configurationNotSaved, "\(Self.before): \(Self.why(error))") }
                }
                return (target, typed)
            }
            return
        }
        SafeFile.later({ () throws -> String in
            let c = try Configuration.read(data), wanted = Configuration.name(typed) ?? "Configuration"
            var name = wanted, n = 2
            while FileManager.default.fileExists(atPath: Self.file(name, folder).path), (try? Self.read(name, folder)) != c { name = "\(wanted) \(n)"; n += 1 }
            do { try Self.write(c, name, folder) } catch { throw AppError(.configurationNotSaved, Self.why(error)) }
            return name
        }) { [weak self] r in
            switch r {
            case .success(let name): self?.load(name, done)
            case .failure(let e): done(AppError(wrapping: e, as: .configurationUnreadable))
            }
        }
    }

    func remove(_ name: String, _ done: @escaping Done) {
        let folder = folder, kept = current.flatMap { n in n == name ? nil : copy.map { ($0, n) } }
        work(.configurationNotSaved, done) {
            try FileManager.default.removeItem(at: Self.file(name, folder))
            return kept
        }
    }

    /// Does it off the main thread, lists what's there then, and remembers which one is in use.
    private func work(_ code: ErrorCode, use: Bool = false, remember: Bool = true, _ done: @escaping Done, _ job: @escaping () throws -> (Configuration, String)?) {
        let folder = folder
        SafeFile.later({ (try job(), Self.all(folder)) }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (used, list)):
                self.list = list
                if use, let c = used?.0 { self.bridge.use(c) }
                if remember {
                    // "Before last load" is written over at the next load, so it's never the one in use.
                    let name = used.flatMap { $0.1 == Self.before ? nil : $0.1 }
                    self.copy = name == nil ? nil : used?.0
                    self.bridge.settings.set(name, forKey: "configuration")
                }
                self.onChange()
                done(nil)
            case .failure(let e): done(e as? AppError ?? AppError(code, Self.why(e)))
            }
        }
    }

    // MARK: The files, off the main thread

    static func file(_ name: String, _ folder: URL) -> URL { folder.appendingPathComponent(name + ".json") }
    private static func why(_ e: Error) -> String { (e as? AppError)?.details ?? e.localizedDescription }
    private static func write(_ c: Configuration, _ name: String, _ folder: URL) throws { try SafeFile.write(c.data, to: file(name, folder)) }
    static func read(_ name: String, _ folder: URL) throws -> Configuration {
        let f = file(name, folder), size = (try FileManager.default.attributesOfItem(atPath: f.path)[.size] as? Int) ?? 0
        guard size <= Configuration.biggest else { throw AppError(.configurationUnreadable, "\(size) bytes is too big") }
        return try Configuration.read(Data(contentsOf: f))
    }
    private static func all(_ folder: URL) -> [Saved] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.map { String($0.dropLast(5)).precomposedStringWithCanonicalMapping }
        return names.sorted { ($0 == before ? 1 : 0, $0.lowercased()) < ($1 == before ? 1 : 0, $1.lowercased()) }.map { n in
            let c = try? read(n, folder)
            return Saved(name: n, mixer: c?.mixer, address: c.map { $0.setup($0.mixer).address } ?? "")
        }
    }
}
