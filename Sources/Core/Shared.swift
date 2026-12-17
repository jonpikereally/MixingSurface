import Foundation

extension Timer {
    /// Repeating timer that keeps running while a menu or an alert is open.
    static func common(_ interval: TimeInterval, _ tick: @escaping () -> Void) -> Timer {
        // Says when to start, because on Linux Timer(timeInterval:) goes off at once (seen on a Pi).
        let t = Timer(fire: Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { _ in tick() }
        t.tolerance = interval / 4
        RunLoop.main.add(t, forMode: .common)
        return t
    }
}

extension SurfaceMIDI {
    /// Picks the Extender from the port names. An X-Touch main unit also has
    /// "X-Touch" in its name, so one that says Ext wins.
    static func pick(_ names: [String]) -> String? {
        let plain = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let touches = names.filter { plain($0).contains("xtouch") }
        return touches.first { plain($0).contains("ext") } ?? touches.first
    }
}

/// Where the settings are kept: UserDefaults on a Mac, a file on a Raspberry Pi.
protocol SettingsStore: AnyObject {
    func string(forKey key: String) -> String?
    func integer(forKey key: String) -> Int
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    /// Several at once; nil takes one away.
    func set(_ new: [String: Any?])
}
extension UserDefaults: SettingsStore {
    func set(_ new: [String: Any?]) { for (k, v) in new { set(v, forKey: k) } }
}
