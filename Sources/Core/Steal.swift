import Foundation

/// "Steal SQ Layers": the SQ's own layers, A to F, copied into the app's 8, where
/// each is one press away instead of pages along a layer. Nothing changes on the SQ.
struct StolenLayers: Equatable {
    /// All 8. Those after `used` are empty.
    let layers: [Layout.Layer]
    let used: Int
    /// How many channels were found, and the ids of those that didn't fit.
    let count: Int, left: [String]

    /// Nil when there's nothing on them. `mixer` is the SQ's layers by strip, "" for an empty one.
    ///
    /// Gaps are closed, and each of the SQ's layers starts a new one here. If that takes
    /// more than 8, a channel that's on several is copied once; if it still does, the SQ's
    /// layers run on into each other, in order, and the end of them is left out.
    init?(_ mixer: [[String]], keepLR: Bool) {
        let n = keepLR ? MCU.strips - 1 : MCU.strips, most = Layout.layerCount
        let all = mixer.enumerated().map { l, strips in strips.filter { !$0.isEmpty && !(keepLR && $0 == Channel.lr.id) }.map { (from: l, id: $0) } }
        var seen = Set<String>()
        let once = all.map { $0.filter { seen.insert($0.id).inserted } }
        guard !seen.isEmpty else { return nil }
        func dealt(_ some: [(from: Int, id: String)]) -> [[(from: Int, id: String)]] {
            stride(from: 0, to: some.count, by: n).map { Array(some[$0..<min($0 + n, some.count)]) }
        }
        let ways = [all.flatMap(dealt), once.flatMap(dealt)]
        let pages = ways.first { $0.count <= most } ?? dealt(once.flatMap { $0 })
        count = seen.count
        left = pages.dropFirst(most).flatMap { $0.map(\.id) }
        used = min(pages.count, most)
        var times: [String: Int] = [:]
        var out = pages.prefix(most).map { page -> Layout.Layer in
            func letter(_ l: Int?) -> String { l.map { String(UnicodeScalar(UInt8(65 + $0))) } ?? "" }
            let a = letter(page.first?.from), z = letter(page.last?.from), name = "SQ " + (a == z ? a : "\(a)-\(z)")
            times[name, default: 0] += 1
            let ids = page.map(\.id), nth = times[name] ?? 1
            return .init(name: nth == 1 ? name : "\(name) \(nth)",
                         strips: ids + Array(repeating: "", count: n - ids.count) + (keepLR ? [Channel.lr.id] : []))
        }
        while out.count < most { out.append(.init(name: "Custom", strips: Array(repeating: "", count: n) + (keepLR ? [Channel.lr.id] : []))) }
        layers = out
    }

    /// "layers 1-5", or "layer 1".
    var places: String { used == 1 ? "layer 1" : "layers 1-\(used)" }
    /// For the Extender's displays.
    var short: String { left.isEmpty ? "Fills \(places)" : "\(left.count) of \(count)\ndon't fit" }
    static let question = "Steal the SQ's layers?"
    /// What saying yes does. `name` is what a channel is called.
    func explained(keepLR: Bool, name: (String) -> String) -> String {
        "Copies the SQ's layers into this app's \(places) and turns off \(Layout.followTitle). All 8 of this app's layers are replaced, so save a configuration first if you want them back. Names, colours, sends buses, Buttons and Knobs and Channel Pages are kept. Nothing changes on the SQ."
            + (left.isEmpty ? "" : "\n\n\(left.count) of the SQ's \(count) channels don't fit and are left out: \(left.map(name).joined(separator: ", ")). To choose which, take some off the SQ's layers first (Setup → Strip Assign)."
                + (keepLR ? " Without Master LR kept on strip 8, each layer holds one more." : ""))
    }
}

extension Layout {
    static let stealTitle = "Steal SQ Layers…"
    static let stealNote = "Copies the SQ's layers into this app's own, one press each instead of pages. With \(followTitle) on, pressing REC 7 and 8 together on the Extender asks for it too."

    /// The app's own layers from then on, whatever the SQ's become.
    func taking(_ s: StolenLayers) -> Layout {
        var l = self
        l.layers = s.layers
        l.followsMixer = false
        return l
    }
}
