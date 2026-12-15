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

    static let opensSurfaceTitle = "Open Virtual Extender Surface Automatically"
    static let opensSurfaceNote = "Opens it whenever MixingSurface starts."
    /// Never chosen: as before it could be, open at the start only when the app is in the Dock alone.
    var opensVirtualSurface: Bool {
        get { settings.object(forKey: "opensVirtualSurface") as? Bool ?? (appPresence == .dock) }
        set {
            guard newValue != opensVirtualSurface || settings.object(forKey: "opensVirtualSurface") == nil else { return }
            settings.set(newValue, forKey: "opensVirtualSurface")
            onChange()
        }
    }
}
