import Foundation

/// `MixingSurface --sq-switch-test <address> <channel id> <eq|gate|comp>...`
///
/// Flips each switch for about three seconds and puts it back, checking the
/// mixer's own snapshot each time. Stops at the first thing it doesn't expect.
enum SwitchTest {
    static func run(_ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        let switches = args.dropFirst(2).compactMap(SQSwitch.init)
        guard args.count >= 3, switches.count == args.count - 2, let c = MixerModel.sq.channel(args[1]), let place = SQSnapshot.place(c) else {
            print("Usage: MixingSurface --sq-switch-test <SQ address> <channel id, such as ip45> <eq, gate or comp, one or more>"); exit(2)
        }
        let port = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        var latest: SQSnapshot?, count = 0, problem: AppError?, listening = false, told: [String] = []
        let reader = NativeReader(host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        reader.keeps = true
        reader.onSnapshot = { latest = $0; count += 1 }
        let listener = NativeReader(host: args[0], port: port) { _ in }
        listener.keeps = true
        listener.onSnapshot = { _ in listening = true }
        listener.onFrame = { if $0.kind == 0xF7 { told.append($0.body.map { String(format: "%02X", $0) }.joined(separator: " ")) } }

        // Ctrl-C mid-test still puts it back.
        var undo: (SQSwitch, Bool)?
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler {
            if let (s, on) = undo { reader.flip(s, c, on); wait(0.5) { false } }
            print("Stopped."); exit(1)
        }
        interrupt.resume()

        func fresh(after s: TimeInterval) -> SQSnapshot? {        // two newer ones, so it can't predate the change
            wait(s) { problem != nil }
            let n = count
            wait(6) { count >= n + 2 || problem != nil }
            return count >= n + 2 ? latest : nil
        }
        func state(_ on: Bool) -> String { on ? "ON" : "OFF" }
        func list(_ d: [Int], _ a: SQSnapshot, _ b: SQSnapshot) -> String {
            d.isEmpty ? "nothing" : d.prefix(12).map { i in
                let at = i - 884 - place * 336
                return String(format: "%@ %02X->%02X", (0..<336).contains(at) ? "+\(at)" : "byte \(i)", a.byte(i), b.byte(i))
            }.joined(separator: ", ") + (d.count > 12 ? " and \(d.count - 12) more" : "")
        }
        func stop(_ why: String) -> Never {
            print("STOPPED: \(why)")
            if let problem { fail(problem) }
            exit(1)
        }

        reader.start(); listener.start()
        wait(NativeReader.patience + 2) { (count > 0 && listening) || problem != nil }
        guard let first = latest, listening, let start = fresh(after: 1) else { fail(problem) }
        let restless = Set(start.differences(from: first))        // things that change by themselves
        print("Connected to \(start.name(place).nonEmpty ?? c.defaultName) (\(c.defaultName)). Changing by itself: \(restless.count) byte(s).")

        for s in switches {
            guard let before = fresh(after: 0), let was = before.isOn(s, c) else { stop("couldn't read \(s.name), so it wasn't touched") }
            print("\n\(s.name) is \(state(was)). Switching it \(state(!was)) for about 3 seconds.")
            told = []
            guard reader.flip(s, c, !was) else { stop("couldn't send it") }
            undo = (s, was)
            let during = fresh(after: 1), toldOn = told
            let changed = during.map { $0.differences(from: before).filter { !restless.contains($0) } } ?? []
            if let during, changed.isEmpty {
                // It may have been that way already, so "putting it back" could be the real change.
                undo = nil
                stop("\(s.name) read \(state(was)) but nothing changed. Nothing more was sent. Check it on the mixer. Told to other apps: \(Set(toldOn).sorted()). Now \(during.isOn(s, c).map(state) ?? "?").")
            }
            told = []
            reader.flip(s, c, was)
            let after = fresh(after: 1)
            print("  changed: \(during.map { list(changed, before, $0) } ?? "couldn't read")")
            print("  told to other apps: \(Set(toldOn).sorted().joined(separator: " | ").nonEmpty ?? "nothing"), then \(Set(told).sorted().joined(separator: " | ").nonEmpty ?? "nothing")")
            guard let after else { stop("the connection was lost. Check on the mixer that \(s.name) is \(state(was)).") }
            let left = after.differences(from: before).filter { !restless.contains($0) }
            print("  put back \(state(was)); still different: \(list(left, before, after))")
            guard after.isOn(s, c) == was, left.isEmpty else { stop("check \(s.name) on the mixer; it should be \(state(was))") }
            undo = nil
            guard during?.isOn(s, c) == !was else { stop("\(s.name) isn't kept where the app thinks") }
            print("  OK")
        }
        reader.cancel(); listener.cancel()
        print("\nAll put back as they were.")
        exit(0)
    }

    private static func wait(_ s: TimeInterval, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    private static func fail(_ e: AppError?) -> Never {
        print(e.map { "\($0.localizedDescription)\n\($0.details)" } ?? "No answer from the mixer.")
        exit(1)
    }
}
