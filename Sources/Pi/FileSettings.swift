import Foundation

/// The Raspberry Pi's settings: one small JSON file with the same names as the
/// Mac app's settings.
final class FileSettings: SettingsStore {
    private let url: URL
    private var values: [String: Any] = [:]
    var onProblem: (AppError) -> Void = { ErrorReporter.log($0) }, onSaved: () -> Void = {}
    /// Why the old settings were set aside, if they were.
    private(set) var unreadable: AppError?

    init(_ url: URL = Platform.data.appendingPathComponent("config.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            guard let v = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
                throw AppError(.settingsUnreadable, "\(url.path): not a list of settings")
            }
            values = v
        } catch {
            SafeFile.setAside(url)
            let e = AppError(wrapping: error, as: .settingsUnreadable)
            unreadable = e
            ErrorReporter.log(e)
        }
    }

    func string(forKey key: String) -> String? { values[key] as? String }
    func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value; save() }
    func set(_ new: [String: Any?]) { for (k, v) in new { values[k] = v }; save() }
    private func save() {
        let all = values, url = url
        SafeFile.later({ try SafeFile.write(JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]), to: url) }) { [weak self] r in
            if case .failure(let e) = r { self?.onProblem(AppError(.settingsNotSaved, "\(url.path): \(e.localizedDescription)")) } else { self?.onSaved() }
        }
    }

    /// `--set mixer=cq mixerAddress=192.168.1.60`: saves all of them, or none if one is wrong.
    /// The address and the fader law belong to the mixer chosen in the same line, or before.
    func change(_ words: [String]) -> String? {
        guard !words.isEmpty else { return "Say what to set, such as mixer=sq mixerAddress=192.168.1.60 midiChannel=1" }
        var new: [(String, Any?)] = [], mixer = string(forKey: "mixer").flatMap(MixerModel.init(rawValue:)) ?? .sq
        let pairs = words.map { $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init) }
        if let p = pairs.last(where: { $0.first == "mixer" }), p.count == 2, let m = MixerModel(rawValue: p[1]) { mixer = m }
        func own(_ k: String) -> String { mixer == .sq ? k : k + "-" + mixer.rawValue }
        for p in pairs {
            guard p.count == 2 else { return "\(p[0]): write it as \(p[0])=something" }
            let (k, v) = (p[0], p[1])
            switch k {
            case "mixer":
                guard MixerModel(rawValue: v) != nil else { return "mixer is sq, cq or dmix" }
                new.append((k, v))
            case "mixerAddress":
                guard Net.number(v) != nil else { return "mixerAddress is four numbers with dots" }
                new.append((own(k), v))
            case "midiChannel":
                guard let n = Int(v), (1...16).contains(n) else { return "midiChannel is 1 to 16" }
                new.append((k, n))
            case "faderLaw":
                guard v == "automatic" || FaderLaw(rawValue: v) != nil else { return "faderLaw is automatic, linear or audio" }
                new.append((own(k), v == "automatic" ? nil : v))
            case "sqRack", "needsTouch", "showLocked":
                guard v == "on" || v == "off" else { return "\(k) is on or off" }
                new.append((k, v == "on"))
            case "readsNames", "showsMeters":
                guard v == "on" || v == "off" else { return "\(k) is on or off" }
                new.append((own(k), v == "on"))
            case "extenderPort": new.append((k, v.isEmpty ? nil : v))
            case "surfaceModel":
                guard SurfaceModel(rawValue: v) != nil else { return "surfaceModel is xtouch_ext or icon_p1m" }
                new.append((k, v))
            default: return "There's no setting called \(k). There are mixer, mixerAddress, midiChannel, faderLaw, readsNames, showsMeters, needsTouch, showLocked, surfaceModel and extenderPort."
            }
        }
        set(Dictionary(new) { $1 })               // the last one counts if it's there twice
        return nil
    }
    var text: String { values.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: "\n") }
}
