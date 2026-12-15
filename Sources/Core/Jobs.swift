import Foundation

/// The buttons whose jobs can be chosen under Buttons and Knobs in Settings.
/// MUTE, SOLO, the faders and turning a knob always do what they say.
enum StripButton: String, CaseIterable {
    case select, knob, rec

    var title: String {
        switch self { case .select: return "SELECT"; case .knob: return "Knob"; case .rec: return "REC" }
    }
}

/// A press, or a hold of half a second, of one of them.
struct Gesture: Hashable {
    let button: StripButton, held: Bool
    init(_ button: StripButton, held: Bool) { self.button = button; self.held = held }
    init?(key: String) {
        let w = key.split(separator: " ")
        guard w.count == 2, let b = StripButton(rawValue: String(w[0])), w[1] == "press" || w[1] == "hold" else { return nil }
        self.init(b, held: w[1] == "hold")
    }
    static let all = StripButton.allCases.flatMap { [Gesture($0, held: false), Gesture($0, held: true)] }

    /// How it's saved: "select hold".
    var key: String { "\(button.rawValue) \(held ? "hold" : "press")" }
    /// After a menu's name: "REC Buttons", "Hold SELECT".
    var menuTitle: String { held ? "Hold \(button.title)" : button == .knob ? "Knob Presses" : "\(button.title) Buttons" }
    /// "Hold SELECT", "Press a knob".
    var title: String { held ? "Hold \(button == .knob ? "a knob" : button.title)" : "Press \(button == .knob ? "a knob" : button.title)" }
}

/// What a press does to its strip.
enum StripJob: String, CaseIterable {
    case nothing, select, sends, spill, centrePan, open, layer

    var title: String {
        switch self {
        case .nothing: return "Nothing"
        case .select: return "Select channel"
        case .sends: return "Sends bus on faders"
        case .spill: return "Spill channel's sends"
        case .centrePan: return "Centre pan"
        case .open: return "Open channel settings"
        case .layer: return "Pick layer"
        }
    }
    /// Under a button on the Virtual Extender Surface.
    var tag: String {
        switch self {
        case .nothing: return ""
        case .select: return "Sel"
        case .sends: return "Bus"
        case .spill: return "Spill"
        case .centrePan: return "Pan"
        case .open: return "Open"
        case .layer: return "Layer"
        }
    }
}

extension MixerModel {
    /// What each press did before they could be chosen.
    func standardJob(_ g: Gesture) -> StripJob {
        switch (g.button, g.held) {
        case (.select, false): return selects ? .select : .sends
        case (.select, true): return selects ? .sends : .nothing
        case (.knob, false): return .centrePan
        case (.knob, true): return .open
        case (.rec, false): return .layer
        case (.rec, true): return .nothing
        }
    }
    /// Nobody has seen a CQ take a selection from an app.
    var jobs: [StripJob] { StripJob.allCases.filter { $0 != .select || selects } }

    static let jobsTitle = "Buttons and Knobs"
    var jobsNote: String {
        "When a button also has a job for holding it, its press happens as it's let go. "
            + "Its bus is the one set for the strip under Sends bus. "
            + "Spilling puts the channel's sends to those 8 buses on the faders, each strip showing its bus's name and meter; MUTE does nothing then, and spilling again or picking a layer goes back."
            + (selects ? "" : " The CQ can't be told which channel is selected.")
    }
}

extension Layout {
    /// What each press does, as chosen. Nothing chosen: what it always did.
    func job(_ g: Gesture, on m: MixerModel) -> StripJob {
        jobs[g.key].flatMap(StripJob.init(rawValue:)).flatMap { m.jobs.contains($0) ? $0 : nil } ?? m.standardJob(g)
    }
    /// The first press that does `j`, for the menu: "REC", "Hold SELECT".
    func gesture(doing j: StripJob, on m: MixerModel) -> Gesture? { Gesture.all.first { job($0, on: m) == j } }
    /// Only buttons and jobs that exist.
    func tidyJobs() -> [String: String] {
        jobs.filter { Gesture(key: $0.key) != nil && StripJob(rawValue: $0.value) != nil }
    }
}
