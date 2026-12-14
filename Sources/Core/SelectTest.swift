import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// `MixingSurface --sq-select-test <address> <channel id>`, such as `ip3`.
///
/// Selects one channel on an SQ, and checks that the mixer says so and that no
/// setting changed. There's nothing to put back.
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
        print("Connected. Selecting \(c.defaultName).")
        selected = nil
        guard reader.select(c) else { fail(problem) }
        wait(3) { selected != nil || problem != nil }
        let said = selected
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
