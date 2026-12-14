import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// `MixingSurface --sq-control-test <address> <channel id> <control>...`, or
/// `--cq-control-test`.
///
/// Moves each setting for about three seconds and puts it back, checking the
/// mixer's own snapshot each time. Stops at the first thing it doesn't expect.
/// `<control>=<number>` sets it, in the mixer's own units, and leaves it there.
/// With `--look` it only prints the settings, and sends nothing.
enum ControlTest {
    static func run(_ m: MixerModel, _ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        let look = args.contains("--look"), args = args.filter { $0 != "--look" }
        let controls: [(s: MixerControl, keep: Int?)] = args.dropFirst(2).compactMap {
            let p = $0.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
            guard let s = MixerControl(rawValue: p[0]), let c = m.channel(args[1]), MixerControl.list(for: c, on: m).contains(s), !s.locked(on: c) else { return nil }
            if p.count == 1 { return (s, nil) }
            guard p.count == 2, let v = Int(p[1]), s.allows(v) else { return nil }
            return (s, v)
        }
        guard args.count >= (look ? 2 : 3), controls.count == args.count - 2, let c = m.channel(args[1]), let place = m.place(c) else {
            print("Usage: MixingSurface --\(m.rawValue)-control-test <\(m.name) address> <channel id, such as ip1> <one or more controls, control=number to set one and leave it there, or --look to only read>")
            let c = args.dropFirst().first.flatMap(m.channel) ?? .input(1)
            print("Controls for \(c.defaultName): " + MixerControl.list(for: c, on: m).filter { !$0.locked(on: c) }.map(\.rawValue).joined(separator: " ")); exit(2)
        }
        let port = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        var latest: MixerSnapshot?, count = 0, problem: AppError?, listening = false, told: [String] = []
        let reader = NativeReader(m, host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        reader.keeps = true
        reader.onSnapshot = { latest = $0; count += 1 }
        // Hears what other apps are told. A CQ takes only one of us, so there it's whatever the CQ tells us.
        let listener = NativeReader(m, host: args[0], port: port) { _ in }
        listener.keeps = true
        listener.onSnapshot = { _ in listening = true }
        if m == .cq { listening = true }
        (m == .cq ? reader : listener).onFrame = { if $0.kind == 0xF7 { told.append($0.body.map { String(format: "%02X", $0) }.joined(separator: " ")) } }

        // Ctrl-C mid-test still puts it back.
        var undo: (MixerControl, Int)?
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler {
            if let (s, v) = undo { reader.set(s, c, v); wait(0.5) { false } }
            print("Stopped."); exit(1)
        }
        interrupt.resume()

        func fresh(after s: TimeInterval) -> MixerSnapshot? {        // two newer ones, so it can't predate the change
            wait(s) { problem != nil }
            let n = count
            wait(6) { count >= n + 2 || problem != nil }
            return count >= n + 2 ? latest : nil
        }
        /// Far enough to see on the mixer's screen: down 6 dB, or an octave up, or twice as long.
        /// Only make-up gain that's already at 0 is ever turned up, by 3 dB.
        func moved(_ s: MixerControl, _ v: Int) -> Int {
            switch s.kind {
            case .toggle: return 1 - v
            case .dB: return v - 6 * 256 >= s.range.lowerBound ? v - 6 * 256 : v + (s == .compGain ? 3 : 6) * 256
            case .frequency: return v + 4608 <= s.range.upperBound ? v + 4608 : v - 4608
            case .time: return v + 1793 <= s.range.upperBound ? v + 1793 : v - 1793
            case .slope: return v < s.range.upperBound ? v + 1 : v - 1
            case .shape: return s.turned(v, by: 1) != v ? s.turned(v, by: 1) : s.turned(v, by: -1)
            case .ratio, .width: return v + 6 <= s.range.upperBound ? v + 6 : v - 6
            }
        }
        func list(_ d: [Int], _ a: MixerSnapshot, _ b: MixerSnapshot) -> String {
            d.isEmpty ? "nothing" : d.prefix(12).map { i in
                let at = i - m.map.blocks - place * m.map.blockSize
                return String(format: "%@ %02X->%02X", (0..<m.map.blockSize).contains(at) ? "+\(at)" : "byte \(i)", a.byte(i), b.byte(i))
            }.joined(separator: ", ") + (d.count > 12 ? " and \(d.count - 12) more" : "")
        }
        func stop(_ why: String) -> Never {
            print("STOPPED: \(why)")
            if let problem { fail(problem) }
            exit(1)
        }

        reader.start(); if m == .sq { listener.start() }
        wait(NativeReader.patience + 2) { (count > 0 && listening) || problem != nil }
        guard let first = latest, listening, let start = fresh(after: 1) else { fail(problem) }
        let restless = Set(start.differences(from: first))        // things that change by themselves
        print("Connected to \(start.name(place).nonEmpty ?? c.defaultName) (\(c.defaultName)). Changing by itself: \(restless.count) byte(s).")

        for s in MixerControl.list(for: c, on: m) where look || controls.contains(where: { $0.s == s }) {
            print("  \(s.name): \(start.value(s, c).map { "\(s.words($0))  (\(s.rawValue)=\($0))" } ?? "?")")
        }
        if look { reader.cancel(); listener.cancel(); exit(0) }

        for (s, keep) in controls {
            guard let before = fresh(after: 0), let at = before.position(s, c), let was = before.value(s, c), s.allows(was) else { stop("couldn't read \(s.name), so it wasn't touched") }
            let want = keep ?? moved(s, was)
            if keep == was { print("\n\(s.name): already \(s.words(was))"); continue }
            print("\n\(s.name): \(s.words(was)). Setting \(s.words(want))\(keep == nil ? " for about 3 seconds" : " and leaving it there").")
            told = []
            guard reader.set(s, c, want) else { stop("couldn't send it") }
            if keep == nil { undo = (s, was) }
            let during = fresh(after: 1), toldOn = told
            let changed = during.map { $0.differences(from: before).filter { !restless.contains($0) } } ?? []
            if during != nil, changed.isEmpty {
                // It may not be kept where the app thinks, so "putting it back" could be the real change.
                undo = nil
                stop("\(s.name) read \(s.words(was)) but nothing changed. Nothing more was sent. Check it on the mixer. Told to other apps: \(Set(toldOn).sorted()).")
            }
            let elsewhere = changed.filter { !(at..<(at + s.size)).contains($0) }
            if keep != nil {
                print("  changed: \(during.map { list(changed, before, $0) } ?? "couldn't read")")
                print("  told to other apps: \(Set(toldOn).sorted().joined(separator: " | ").nonEmpty ?? "nothing")")
                guard let got = during?.value(s, c), got == want else { stop("\(s.name) is now \(during?.value(s, c).map(s.words) ?? "unknown"). Check it on the mixer.") }
                guard elsewhere.isEmpty else { stop("something else changed too while \(s.name) was set") }
                print("  OK")
                continue
            }
            told = []
            reader.set(s, c, was)
            let after = fresh(after: 1)
            print("  changed: \(during.map { list(changed, before, $0) } ?? "couldn't read")")
            print("  told to other apps: \(Set(toldOn).sorted().joined(separator: " | ").nonEmpty ?? "nothing"), then \(Set(told).sorted().joined(separator: " | ").nonEmpty ?? "nothing")")
            guard let after else { stop("the connection was lost. Check on the mixer that \(s.name) is \(s.words(was)).") }
            let left = after.differences(from: before).filter { !restless.contains($0) }
            print("  put back to \(after.value(s, c).map(s.words) ?? "?"); still different: \(list(left, before, after))")
            guard after.value(s, c) == was, left.isEmpty else { stop("check \(s.name) on the mixer; it should be \(s.words(was))") }
            undo = nil
            guard elsewhere.isEmpty else { stop("something else changed too while \(s.name) was moved") }
            guard let got = during?.value(s, c), got == want else { stop("the mixer made that \(during?.value(s, c).map(s.words) ?? "?")") }
            print("  OK")
        }
        reader.cancel(); listener.cancel()
        print(controls.allSatisfy { $0.keep == nil } ? "\nAll put back as they were." : "\nDone.")
        exit(0)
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
