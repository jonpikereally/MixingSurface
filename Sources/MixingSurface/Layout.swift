import Foundation

/// What the strips and buttons control. Saved as JSON in
/// ~/Library/Application Support/MixingSurface/layout.json.
struct Layout: Codable, Equatable {
    struct Layer: Codable, Equatable {
        var name: String
        /// Channel ids ("ip1", "lr", "dca3"…); "" is an empty strip.
        var strips: [String]
    }
    struct Label: Codable, Equatable {
        var name: String
        var colour: Int
    }
    var layers: [Layer]
    /// Buses picked by the SELECT buttons; "" does nothing.
    var buses: [String]
    /// By channel id, so a channel keeps its name on every layer.
    var labels: [String: Label] = [:]
    /// SOLO 1-8 press the mixer's SoftKeys 1-8. Off unless asked for: a
    /// SoftKey can recall a scene.
    var soloPressesSoftKeys = false

    static let layerCount = 8
    static let colours = ["Off", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]

    static let standard: Layout = {
        func seven(_ name: String, _ c: [Channel]) -> Layer {
            var ids = c.prefix(7).map(\.id)
            while ids.count < 7 { ids.append("") }
            return Layer(name: name, strips: ids + [Channel.lr.id])
        }
        func inputs(_ from: Int) -> Layer { seven("Ip \(from)-\(from + 6)", (from...(from + 6)).map { .input($0) }) }
        return Layout(layers: [inputs(1), inputs(8), inputs(15), inputs(22), inputs(29),
                               seven("FX returns", (1...4).map { .fxReturn($0) }),
                               seven("Aux masters", (1...7).map { .aux($0) }),
                               seven("DCAs", (1...7).map { .dca($0) })],
                      buses: (1...8).map { Bus.aux($0).id })
    }()

    func channel(layer: Int, strip: Int) -> Channel? {
        guard layers.indices.contains(layer), layers[layer].strips.indices.contains(strip) else { return nil }
        return Channel(id: layers[layer].strips[strip])
    }
    func bus(_ i: Int) -> Bus? { buses.indices.contains(i) ? Bus(id: buses[i]) : nil }
    func name(_ c: Channel) -> String {
        let n = labels[c.id]?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return n.isEmpty ? c.defaultName : n
    }
    func colour(_ c: Channel) -> Int {
        let v = labels[c.id]?.colour ?? 7
        return Layout.colours.indices.contains(v) ? v : 7
    }

    /// A file edited by hand, or from another version, can't leave a strip missing.
    func repaired() -> Layout {
        var l = self
        l.layers = (0..<Layout.layerCount).map { i in
            var layer = i < layers.count ? layers[i] : Layout.standard.layers[i]
            layer.strips = (0..<MCU.strips).map { s in
                let id = s < layer.strips.count ? layer.strips[s] : ""
                return Channel(id: id) == nil ? "" : id
            }
            return layer
        }
        l.buses = (0..<MCU.strips).map { i in
            let id = i < buses.count ? buses[i] : ""
            return Bus(id: id) == nil ? "" : id
        }
        return l
    }
}

enum LayoutStore {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MixingSurface", isDirectory: true)
    }
    static var file: URL { folder.appendingPathComponent("layout.json") }

    static func load(from url: URL = file) throws -> Layout {
        guard FileManager.default.fileExists(atPath: url.path) else { return .standard }
        do { return try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)).repaired() }
        catch { throw AppError(.layoutUnreadable, "\(url.path): \(error.localizedDescription)") }
    }

    static func save(_ layout: Layout, to url: URL = file) throws {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            // Written beside the old file, then swapped in, so a crash can't leave half a layout.
            let new = url.appendingPathExtension("new")
            try e.encode(layout).write(to: new)
            guard rename(new.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch { throw AppError(.layoutNotSaved, "\(url.path): \(error.localizedDescription)") }
    }

    /// Keeps a file that couldn't be read, so saving a new layout doesn't destroy it.
    static func setAside(_ url: URL = file) {
        let old = url.deletingLastPathComponent().appendingPathComponent("layout-unreadable.json")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }
}
