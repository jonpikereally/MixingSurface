import Foundation

/// What the strips and buttons control. Saved as JSON in
/// `Platform.data`, one file per mixer family:
/// layout.json for the SQ and layout-cq.json for the CQ.
struct Layout: Codable, Equatable {
    struct Layer: Codable, Equatable {
        var name: String
        /// Channel ids ("ip1", "lr", "dca3"…); "" is an empty strip.
        var strips: [String]
    }
    struct Label: Codable, Equatable {
        var name: String
        var colour: Int?        // nil: the mixer's own, or white
    }
    var layers: [Layer]
    /// Each strip's sends bus, the same on every layer; "" is none.
    var buses: [String]
    /// By channel id, so a channel keeps its name on every layer.
    var labels: [String: Label] = [:]
    /// SOLO buttons press the mixer's SoftKeys. Off unless asked for: a
    /// SoftKey can recall a scene.
    var soloPressesSoftKeys = false
    /// When on, strip 8 always controls Master LR (or the active bus master in
    /// sends mode) on every layer, and standard layers are grouped in banks of 7.
    /// When off, all 8 strips are free per layer and standard layers use banks of 8.
    var keepLROnStrip8 = true
    /// SQ: the strips come from the mixer's own layers, A to F, instead of
    /// `layers`, as "Use SQ Layers" does in MixPad. `layers` is kept for later.
    var followsMixer = false
    /// What SELECT, the knobs and REC do, by `Gesture.key` ("select hold") and
    /// `StripJob` name. A press that isn't here does what it always did (`Jobs.swift`).
    var jobs: [String: String] = [:]
    /// What's on an open channel's pages, by `PageSet` ("input", "mix"). One that
    /// isn't here has the standard ones (`Pages.swift`).
    var pages: [String: [ChannelPage]] = [:]

    static let layerCount = 8
    static let colours = ["Off", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]

    init(layers: [Layer], buses: [String], labels: [String: Label] = [:], soloPressesSoftKeys: Bool = false, keepLROnStrip8: Bool = true, followsMixer: Bool = false) {
        self.layers = layers
        self.buses = buses
        self.labels = labels
        self.soloPressesSoftKeys = soloPressesSoftKeys
        self.keepLROnStrip8 = keepLROnStrip8
        self.followsMixer = followsMixer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layers = try c.decode([Layer].self, forKey: .layers)
        buses = try c.decode([String].self, forKey: .buses)
        labels = try c.decodeIfPresent([String: Label].self, forKey: .labels) ?? [:]
        soloPressesSoftKeys = try c.decodeIfPresent(Bool.self, forKey: .soloPressesSoftKeys) ?? false
        followsMixer = try c.decodeIfPresent(Bool.self, forKey: .followsMixer) ?? false
        jobs = try c.decodeIfPresent([String: String].self, forKey: .jobs) ?? [:]
        pages = try c.decodeIfPresent([String: [ChannelPage]].self, forKey: .pages) ?? [:]
        if let saved = try c.decodeIfPresent(Bool.self, forKey: .keepLROnStrip8) {
            keepLROnStrip8 = saved
        } else {
            keepLROnStrip8 = !layers.isEmpty && layers.allSatisfy { $0.strips.count >= MCU.strips && $0.strips[MCU.strips - 1] == Channel.lr.id }
        }
    }

    static func standard(_ m: MixerModel, keepLROnStrip8: Bool = true) -> Layout {
        switch (m, keepLROnStrip8) {
        case (.sq, true): return standardSQ
        case (.sq, false): return standardSQ8
        case (.cq, true): return standardCQ
        case (.cq, false): return standardCQ8
        case (.dmix, true): return standardDMix
        case (.dmix, false): return standardDMix8
        }
    }

    private static func seven(_ name: String, _ c: [Channel]) -> Layer {
        var ids = c.prefix(7).map(\.id)
        while ids.count < 7 { ids.append("") }
        return Layer(name: name, strips: ids + [Channel.lr.id])
    }

    private static func eight(_ name: String, _ c: [Channel]) -> Layer {
        var ids = c.prefix(8).map(\.id)
        while ids.count < 8 { ids.append("") }
        return Layer(name: name, strips: ids)
    }

    private static let standardCQ = Layout(
        layers: [seven("Ip 1-7", (1...7).map { .input($0) }), seven("Ip 8-14", (8...14).map { .input($0) }),
                 seven("Ip 15-16, ST, USB, BT", [.input(15), .input(16), .stereo(1), .stereo(2), .usb, .bluetooth]),
                 seven("FX", (1...4).map { .fxReturn($0) }), seven("Outputs", (1...6).map { .aux($0) }),
                 seven("DCAs", (1...4).map { .dca($0) }), seven("Custom 1", []), seven("Custom 2", [])],
        buses: (1...6).map { Bus.aux($0).id } + (1...2).map { Bus.fx($0).id },
        keepLROnStrip8: true)

    private static let standardCQ8 = Layout(
        layers: [eight("Ip 1-8", (1...8).map { .input($0) }), eight("Ip 9-16", (9...16).map { .input($0) }),
                 Layer(name: "ST, USB, BT, LR", strips: [Channel.stereo(1).id, Channel.stereo(2).id, Channel.usb.id, Channel.bluetooth.id, "", "", "", Channel.lr.id]),
                 eight("FX", (1...4).map { .fxReturn($0) }),
                 Layer(name: "Outputs", strips: (1...6).map { Channel.aux($0).id } + ["", Channel.lr.id]),
                 eight("DCAs", (1...4).map { .dca($0) }), eight("Custom 1", []), eight("Custom 2", [])],
        buses: (1...6).map { Bus.aux($0).id } + (1...2).map { Bus.fx($0).id },
        keepLROnStrip8: false)

    /// The first five layers: inputs in order, a stereo pair on one
    /// strip. `rights` are the pairs' right halves.
    private static func inputLayers(keepLR: Bool, without rights: Set<Int>, count: Int = 48) -> [Layer] {
        let all = (1...count).filter { !rights.contains($0) }, n = keepLR ? 7 : 8
        return (0..<5).map { i in
            let some = Array(all.dropFirst(i * n).prefix(n))
            guard let a = some.first, let z = some.last else { return keepLR ? seven("Custom", []) : eight("Custom", []) }
            let name = "Ip \(a)-\(rights.contains(z + 1) ? z + 1 : z)", c = some.map { Channel.input($0) }
            return keepLR ? seven(name, c) : eight(name, c)
        }
    }

    /// The same layout after stereo pairs were made or split on the mixer. The
    /// input layers are dealt out again unless their strips were chosen by hand.
    /// Saved layouts are always the ones for no pairs.
    func dealt(from old: Set<Int>, to new: Set<Int>, on m: MixerModel) -> Layout {
        guard (m == .sq || m == .dmix), old != new else { return self }
        let count = m == .dmix ? 128 : 48
        for keep in [keepLROnStrip8, !keepLROnStrip8] {
            let a = Layout.inputLayers(keepLR: keep, without: old, count: count), b = Layout.inputLayers(keepLR: keep, without: new, count: count)
            guard layers.count >= a.count, zip(layers, a).allSatisfy({ $0.strips == $1.strips }) else { continue }
            var l = self
            for i in a.indices { l.layers[i] = Layer(name: layers[i].name == a[i].name ? b[i].name : layers[i].name, strips: b[i].strips) }
            return l
        }
        return self
    }

    private static let standardSQ: Layout = {
        return Layout(layers: inputLayers(keepLR: true, without: []) + [
                               seven("FX returns", (1...4).map { .fxReturn($0) }),
                               seven("Aux masters", (1...7).map { .aux($0) }),
                               seven("DCAs", (1...7).map { .dca($0) })],
                      buses: (1...8).map { Bus.aux($0).id },
                      keepLROnStrip8: true)
    }()

    private static let standardSQ8: Layout = {
        return Layout(layers: inputLayers(keepLR: false, without: []) + [
                               eight("FX returns", (1...8).map { .fxReturn($0) }),
                               eight("Aux masters", (1...8).map { .aux($0) }),
                               seven("DCAs & LR", (1...7).map { .dca($0) })],
                      buses: (1...8).map { Bus.aux($0).id },
                      keepLROnStrip8: false)
    }()

    private static let standardDMix: Layout = {
        return Layout(layers: inputLayers(keepLR: true, without: [], count: 128) + [
                               seven("FX returns", (1...7).map { .fxReturn($0) }),
                               seven("Aux masters", (1...7).map { .aux($0) }),
                               seven("VCAs", (1...7).map { .dca($0) })],
                      buses: (1...8).map { Bus.aux($0).id },
                      keepLROnStrip8: true)
    }()

    private static let standardDMix8: Layout = {
        return Layout(layers: inputLayers(keepLR: false, without: [], count: 128) + [
                               eight("FX returns", (1...8).map { .fxReturn($0) }),
                               eight("Aux masters", (1...8).map { .aux($0) }),
                               seven("VCAs & LR", (1...7).map { .dca($0) })],
                      buses: (1...8).map { Bus.aux($0).id },
                      keepLROnStrip8: false)
    }()

    /// `rights` as in `dealt`.
    func hasStandardLayers(for m: MixerModel, without rights: Set<Int> = []) -> Bool {
        let l = dealt(from: rights, to: [], on: m).layers
        return l == Layout.standard(m, keepLROnStrip8: true).layers || l == Layout.standard(m, keepLROnStrip8: false).layers
    }

    func withKeepLROnStrip8(_ keep: Bool, for m: MixerModel, rebank: Bool) -> Layout {
        var l = self
        l.keepLROnStrip8 = keep
        if rebank { l.layers = Layout.standard(m, keepLROnStrip8: keep).layers }
        return l
    }

    /// From the app's own layers, or from `others` in their place.
    func channel(layer: Int, strip: Int, on m: MixerModel, of others: [Layer]? = nil) -> Channel? {
        let layers = others ?? layers
        guard layers.indices.contains(layer), layers[layer].strips.indices.contains(strip) else { return nil }
        if keepLROnStrip8, strip == MCU.strips - 1 { return .lr }
        return m.channel(layers[layer].strips[strip])
    }
    func bus(_ i: Int, on m: MixerModel) -> Bus? { buses.indices.contains(i) ? m.bus(buses[i]) : nil }
    func typedName(_ c: Channel) -> String? { labels[c.id]?.name.trimmingCharacters(in: .whitespaces).nonEmpty }
    func pickedColour(_ c: Channel) -> Int? { labels[c.id]?.colour.flatMap { Layout.colours.indices.contains($0) ? $0 : nil } }

    /// A file edited by hand, or from another version, can't leave a strip missing.
    func repaired(for m: MixerModel) -> Layout {
        var l = self
        l.layers = (0..<Layout.layerCount).map { i in
            var layer = i < layers.count ? layers[i] : Layout.standard(m).layers[i]
            layer.strips = (0..<MCU.strips).map { s in
                let id = s < layer.strips.count ? layer.strips[s] : ""
                return m.channel(id) == nil ? "" : id
            }
            return layer
        }
        l.buses = (0..<MCU.strips).map { i in
            let id = i < buses.count ? buses[i] : ""
            return m.bus(id) == nil ? "" : id
        }
        l.jobs = tidyJobs()
        l.pages = tidyPages(on: m)
        return l
    }
}

enum LayoutStore {
    static var folder: URL { Platform.data }
    static func file(_ m: MixerModel) -> URL {
        switch m {
        case .sq: return folder.appendingPathComponent("layout.json")
        case .cq: return folder.appendingPathComponent("layout-cq.json")
        case .dmix: return folder.appendingPathComponent("layout-dmix.json")
        }
    }

    static func load(_ m: MixerModel, from url: URL? = nil) throws -> Layout {
        let url = url ?? file(m)
        guard FileManager.default.fileExists(atPath: url.path) else { return .standard(m) }
        do { return try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)).repaired(for: m) }
        catch { throw AppError(.layoutUnreadable, "\(url.path): \(error.localizedDescription)") }
    }

    static func save(_ layout: Layout, _ m: MixerModel, to url: URL? = nil) throws {
        let url = url ?? file(m)
        do {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try SafeFile.write(e.encode(layout), to: url)
        } catch { throw AppError(.layoutNotSaved, "\(url.path): \(error.localizedDescription)") }
    }

    /// Keeps a file that couldn't be read, so saving a new layout doesn't destroy it.
    static func setAside(_ m: MixerModel, _ url: URL? = nil) {
        let url = url ?? file(m)
        SafeFile.setAside(url)
    }
}
