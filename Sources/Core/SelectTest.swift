import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// `MixingSurface --sq-select-test <address> <channel id>`, such as `ip3`.
///
/// Selects one channel on an SQ, and checks that the mixer says so and that no
/// setting changed. There's nothing to put back. The SQ selects by strip, of the
/// layer it's showing (`SQLayerGuess`): if the first guess picks another channel,
/// that says which layer it's on, and the channel is tried again from there.
enum SelectTest {
    static func run(_ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard args.count == 2, let c = MixerModel.sq.channel(args[1]), MixerModel.sq.place(c) != nil else {
            print("Usage: MixingSurface --sq-select-test <SQ address> <channel id, such as ip3>"); exit(2)
        }
        let port = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        var latest: MixerSnapshot?, count = 0, problem: AppError?, selected: Channel??
        let reader = NativeReader(.sq, host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        reader.keeps = true
        reader.onSnapshot = { latest = $0; count += 1 }
        reader.onFrame = { if let c = MixerSnapshot.selected($0) { selected = .some(c) } }
        func fresh() -> MixerSnapshot? {                // two newer ones, so it can't predate the change
            let n = count
            wait(6) { count >= n + 2 || problem != nil }
            return count >= n + 2 ? latest : nil
        }
        reader.start()
        wait(NativeReader.patience + 2) { count > 0 || problem != nil }
        guard let first = latest, let before = fresh() else { fail(problem) }
        let restless = Set(before.differences(from: first))        // things that change by themselves
        let layers = before.layers
        var guess = SQLayerGuess()
        func letter(_ l: Int) -> String { String(UnicodeScalar(UInt8(65 + l))) }
        guard let strip = layers.isEmpty ? MixerModel.sq.place(c).map({ $0 % 16 }) : guess.strip(of: c.id, in: layers) else {
            print("\(c.defaultName) isn't on any of the SQ's layers, so it can't be selected."); reader.cancel(); exit(1)
        }
        print("Connected. Selecting \(c.defaultName), from strip \(strip + 1).")
        selected = nil
        guard reader.select(c, strip: strip) else { fail(problem) }
        wait(3) { selected != nil || problem != nil }
        var said = selected
        if case .some(.some(let got)) = said, got != c, !layers.isEmpty {
            guess.heard(got.id, strip: strip, in: layers)
            let on = guess.known.map { "layer \(letter($0))" } ?? "another layer"
            if let again = guess.strip(of: c.id, in: layers) {
                print("It selected \(got.defaultName), so it's showing \(on). Selecting \(c.defaultName) from strip \(again + 1).")
                selected = nil
                guard reader.select(c, strip: again) else { fail(problem) }
                wait(3) { selected != nil || problem != nil }
                said = selected
            } else {
                print("It selected \(got.defaultName), so it's showing \(on), and \(c.defaultName) isn't on it. The SQ can only select a channel on the layer it's showing.")
            }
        }
        guard let after = fresh() else { fail(problem) }
        reader.cancel()
        let changed = after.differences(from: before).filter { !restless.contains($0) }
        let ok = said == .some(c)
        print(ok ? "The mixer says \(c.defaultName) is selected." : "The mixer didn't say it's selected. Look at its Sel light.")
        print("Settings that changed: \(changed.isEmpty ? "none" : changed.prefix(12).map { "byte \($0) " + String(format: "%02X->%02X", before.byte($0), after.byte($0)) }.joined(separator: ", "))")
        exit(ok && changed.isEmpty ? 0 : 1)
    }

    private static func wait(_ s: TimeInterval, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    private static func fail(_ e: AppError?) -> Never {
        print(e.map { "\($0.localizedDescription)\n\($0.details)" } ?? "No answer from the mixer.")
        exit(1)
    }
}
