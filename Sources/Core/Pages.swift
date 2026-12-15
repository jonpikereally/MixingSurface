import Foundation

/// Channels whose settings are on the same pages when they're opened.
enum PageSet: String, CaseIterable {
    case input, mix
    init(_ c: Channel) { if case .input = c { self = .input } else { self = .mix } }
    var title: String { self == .input ? "Inputs" : "Auxes and LR" }
    /// One of them, to ask what it has.
    var example: Channel { self == .input ? .input(1) : .lr }
}

/// What knobs 2 to 8 do on one page of an open channel. Knob 1 always goes back
/// (press) and turns the pages.
struct ChannelPage: Codable, Equatable {
    var name: String
    /// `KnobItem` ids; "" is a knob that does nothing.
    var knobs: [String]

    static let knobCount = MCU.strips - 1
    static let most = 10
    static let new = ChannelPage(name: "New page", knobs: Array(repeating: "", count: knobCount))
}

/// Something a knob can be given. Most are one setting of the mixer's, by its own
/// name (`MixerControl`); an EQ band also comes as one knob that does all of it.
struct KnobItem: Equatable {
    let id: String
    /// What it needs the mixer to have.
    let control: MixerControl
    let title: String
    let job: Job

    enum Job: Equatable {
        /// Turning changes `value`, and a press switches it on and off.
        case dynamics(on: MixerControl, value: MixerControl)
        /// Turning changes it. Its switch is on another knob.
        case detail(on: MixerControl)
        /// A press moves on to the next of these.
        case band([MixerControl])
        case onOff
    }

    private static let bands: [(id: String, parts: [MixerControl])] = [
        ("lf", [.lfGain, .lfFreq, .lfWidth, .lfShape]), ("lm", [.lmGain, .lmFreq, .lmWidth]),
        ("hm", [.hmGain, .hmFreq, .hmWidth]), ("hf", [.hfGain, .hfFreq, .hfWidth, .hfShape]),
    ]
    /// In the order they're offered. The same setting isn't offered twice, so there's no high-pass frequency by itself.
    static let all: [KnobItem] = {
        func dynamics(_ on: MixerControl, _ value: MixerControl, _ what: String) -> KnobItem {
            .init(id: on.rawValue, control: on, title: "\(on.name) \(what) + on/off", job: .dynamics(on: on, value: value))
        }
        func detail(_ c: MixerControl, _ on: MixerControl) -> KnobItem { .init(id: c.rawValue, control: c, title: c.name, job: .detail(on: on)) }
        func onOff(_ c: MixerControl) -> KnobItem { .init(id: c.rawValue, control: c, title: "\(c.name) on/off", job: .onOff) }
        return [dynamics(.hpf, .hpfFreq, "frequency"), detail(.hpfSlope, .hpf), dynamics(.gate, .gateThreshold, "threshold")]
            + [.gateDepth, .gateAttack, .gateHold, .gateRelease].map { detail($0, .gate) }
            + [dynamics(.comp, .compThreshold, "threshold")] + [.compRatio, .compAttack, .compRelease, .compGain].map { detail($0, .comp) }
            + bands.map { .init(id: $0.id, control: $0.parts[0], title: "EQ \($0.id.uppercased()), all settings", job: .band($0.parts)) }
            + [onOff(.eq)] + bands.flatMap { $0.parts.map { detail($0, .eq) } }
            + [onOff(.geq)] + MixerControl.graphic.map { detail($0, .geq) }
    }()
    private static let byID = Dictionary(all.map { ($0.id, $0) }) { a, _ in a }
    static func find(_ id: String) -> KnobItem? { byID[id] }
    static func list(for s: PageSet, on m: MixerModel) -> [KnobItem] {
        let has = Set(MixerControl.list(for: s.example, on: m))
        return all.filter { has.contains($0.control) }
    }

    /// Those that start a new group in a menu.
    var startsGroup: Bool { ["gate", "comp", "lf", "eq", "geq"].contains(id) }

    /// What the display calls it, longest first: there are 7 letters for this and the value.
    /// `clashes` when the page has the gate's and the compressor's of the same thing.
    func labels(clashes: Bool) -> [String] {
        switch control {
        case .hpf: return ["HPF", "HP"]
        case .gate: return ["Gate", "Gt"]
        case .comp: return ["Comp", "Cmp", "Cp"]
        case .hpfSlope: return ["Slp"]
        case .gateDepth: return ["Dep"]
        case .gateAttack: return clashes ? ["GAt", "GA"] : ["Att", "A"]
        case .gateHold: return ["Hold", "H"]
        case .gateRelease: return clashes ? ["GRl", "GR"] : ["Rel", "R"]
        case .compRatio: return ["Ratio", "Rat", "Ra"]
        case .compAttack: return clashes ? ["CAt", "CA"] : ["Att", "A"]
        case .compRelease: return clashes ? ["CRl", "CR"] : ["Rel", "R"]
        case .compGain: return ["Gain", "Gn"]
        case .eq: return ["EQ"]
        case .geq: return ["GEQ"]
        case .lfWidth, .lmWidth, .hmWidth, .hfWidth: return [control.rawValue.prefix(2).uppercased() + "w", control.rawValue.prefix(2).uppercased()]
        case .lfGain, .lfFreq, .lfShape, .lmGain, .lmFreq, .hmGain, .hmFreq, .hfGain, .hfFreq, .hfShape: return [control.rawValue.prefix(2).uppercased()]
        default: return [control.label]
        }
    }
    /// The gate's or compressor's of the same thing.
    var twin: String? {
        switch control {
        case .gateAttack: return MixerControl.compAttack.rawValue
        case .compAttack: return MixerControl.gateAttack.rawValue
        case .gateRelease: return MixerControl.compRelease.rawValue
        case .compRelease: return MixerControl.gateRelease.rawValue
        default: return nil
        }
    }
}

extension Layout {
    private static func page(_ name: String, _ ids: [String]) -> ChannelPage {
        .init(name: name, knobs: ids + Array(repeating: "", count: ChannelPage.knobCount - ids.count))
    }
    private static let compressorPage = page("compressor", ["comp", "compRatio", "compAttack", "compRelease", "compGain"])
    private static let inputPages = [page("main settings", ["hpf", "gate", "comp", "lf", "lm", "hm", "hf"]),
                                     page("high-pass and gate", ["hpf", "hpfSlope", "gate", "gateDepth", "gateAttack", "gateHold", "gateRelease"]),
                                     compressorPage]
    /// The same knobs where it has the same things, then the graphic EQ, seven bands at a time.
    private static let mixPages = [page("main settings", ["geq", "", "comp", "lf", "lm", "hm", "hf"]), compressorPage]
        + stride(from: 0, to: MixerControl.graphic.count, by: ChannelPage.knobCount).map { from in
            let bands = MixerControl.graphic[from..<min(from + ChannelPage.knobCount, MixerControl.graphic.count)]
            return page("graphic EQ, \(bands.first?.label ?? "") to \(bands.last?.label ?? "")", bands.map(\.rawValue))
        }
    /// Without what this mixer doesn't have.
    static func standardPages(_ s: PageSet, on m: MixerModel) -> [ChannelPage] {
        let has = Set(KnobItem.list(for: s, on: m).map(\.id))
        return (s == .input ? inputPages : mixPages).map { .init(name: $0.name, knobs: $0.knobs.map { has.contains($0) ? $0 : "" }) }
            .filter { $0.knobs.contains { !$0.isEmpty } }
    }

    /// As chosen, or the standard ones.
    func channelPages(_ s: PageSet, on m: MixerModel) -> [ChannelPage] { pages[s.rawValue] ?? Layout.standardPages(s, on: m) }
    func hasStandardPages(_ s: PageSet) -> Bool { pages[s.rawValue] == nil }
    /// Keeps them only when they aren't the standard ones. None at all means those too.
    mutating func setPages(_ new: [ChannelPage], _ s: PageSet, on m: MixerModel) {
        let tidy = Layout.tidy(new, s, on: m)
        pages[s.rawValue] = tidy.isEmpty || tidy == Layout.standardPages(s, on: m) ? nil : tidy
    }
    mutating func editPages(_ s: PageSet, on m: MixerModel, _ edit: (inout [ChannelPage]) -> Void) {
        var p = channelPages(s, on: m)
        edit(&p)
        setPages(p, s, on: m)
    }
    static let pagesTitle = "Channel Pages"
    static let pagesNote = "What knobs 2–8 do while a channel is open. Knob 1 always turns the pages, and pressing it goes back. A press switches anything marked “+ on/off”. On “all settings” of an EQ band, presses step through its gain, frequency, width and shape, and holding switches the EQ. A page with nothing on it is skipped. An aux's compressor is shown but can't be changed."
    private static func tidy(_ p: [ChannelPage], _ s: PageSet, on m: MixerModel) -> [ChannelPage] {
        let has = Set(KnobItem.list(for: s, on: m).map(\.id))
        return p.prefix(ChannelPage.most).enumerated().map { n, page in
            ChannelPage(name: page.name.clean(24).nonEmpty ?? "Page \(n + 1)",
                        knobs: (0..<ChannelPage.knobCount).map { page.knobs.indices.contains($0) && has.contains(page.knobs[$0]) ? page.knobs[$0] : "" })
        }
    }
    /// Only pages and settings that exist.
    func tidyPages(on m: MixerModel) -> [String: [ChannelPage]] {
        var l = self
        l.pages = [:]
        for s in PageSet.allCases { if let p = pages[s.rawValue] { l.setPages(p, s, on: m) } }
        return l.pages
    }
}
