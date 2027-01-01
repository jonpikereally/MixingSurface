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
        pick(names, for: .xTouchExtender)
    }

    /// Picks the preferred MIDI port for the selected control surface model.
    static func pick(_ names: [String], for model: SurfaceModel) -> String? {
        let plain = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        switch model {
        case .xTouchExtender:
            let touches = names.filter { plain($0).contains("xtouch") }
            return touches.first { plain($0).contains("ext") } ?? touches.first
        case .iconP1M:
            let matches = names.filter {
                let p = plain($0)
                return p.contains("p1m") || (p.contains("icon") && p.contains("p1"))
            }
            guard !matches.isEmpty else { return nil }
            let usable = matches.filter {
                let p = plain($0)
                return !p.contains("port4") && !p.contains("imap") && !p.hasSuffix("p1m4")
            }
            let pool = usable.isEmpty ? matches : usable
            if let port1 = pool.first(where: { plain($0).contains("port1") }) { return port1 }
            // ALSA names the first MIDI port without a numeric suffix ("iCON P1-M" vs "iCON P1-M 2").
            if let first = pool.first(where: {
                let parts = $0.split(separator: " ")
                return parts.last.map { Int($0) == nil } ?? true
            }) { return first }
            return pool.first
        }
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
