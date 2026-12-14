import Foundation

/// Where the app appears on macOS.
enum AppPresence: String, CaseIterable {
    case menuBar, dock, both

    var title: String {
        switch self {
        case .menuBar: return "Menu Bar Only"
        case .dock: return "Dock Only"
        case .both: return "Dock and Menu Bar"
        }
    }
    var showsInDock: Bool { self == .dock || self == .both }
    var showsInMenuBar: Bool { self == .menuBar || self == .both }
}

extension Bridge {
    var appPresence: AppPresence {
        get { settings.string(forKey: "appPresence").flatMap(AppPresence.init(rawValue:)) ?? .menuBar }
        set {
            guard newValue != appPresence else { return }
            settings.set(newValue.rawValue, forKey: "appPresence")
            onChange()
        }
    }
}
