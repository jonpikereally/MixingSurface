import Foundation

/// `MixingSurface --sq-solo-test <address> <channel id>`, such as `ip45`.
///
/// Switches one channel's solo (PAFL) on for about three seconds and off again.
/// The mixer doesn't answer whoever switched it and solo isn't in its snapshot,
/// but it tells every other app, so a second connection listens for that.
enum SoloTest {
    static func run(_ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard args.count >= 2, let c = MixerModel.sq.channel(args[1]), SQSnapshot.place(c) != nil else {
            print("Usage: MixingSurface --sq-solo-test <SQ address> <channel id, such as ip45>"); exit(2)
        }
        let port = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        var snapshot: SQSnapshot?, listening = false, problem: AppError?, told: [Bool] = [], soloed = false
        let reader = NativeReader(host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        reader.keeps = true
        reader.onSnapshot = { snapshot = $0 }
        let listener = NativeReader(host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        listener.keeps = true
        listener.onSnapshot = { _ in listening = true }
        listener.onFrame = { if let (who, on) = SQSnapshot.solo($0), who == c { told.append(on) } }

        // Ctrl-C mid-test still switches it off.
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler {
            if soloed { reader.solo(c, false); wait(0.5) { false } }
            print("Stopped."); exit(1)
        }
        interrupt.resume()

        reader.start(); listener.start()
        wait(NativeReader.patience + 2) { (snapshot != nil && listening) || problem != nil }
        guard let snapshot, listening, problem == nil else { fail(problem) }
        let name = SQSnapshot.place(c).flatMap { snapshot.name($0).nonEmpty } ?? c.defaultName
        print("Connected. \(name) (\(c.defaultName)) solo ON for about 3 seconds.")
        told = []
        guard reader.solo(c, true) else { fail(problem) }
        soloed = true
        wait(3) { problem != nil }
        let on = told == [true]
        print(on ? "The mixer told the other connection it's on." : "The mixer didn't tell the other connection.")
        print("Solo OFF.")
        told = []
        let sent = reader.solo(c, false)
        wait(3) { !told.isEmpty || problem != nil }
        let off = sent && told == [false]
        soloed = !off
        reader.cancel(); listener.cancel()
        print(off ? "The mixer told the other connection it's off." : "No word that it's off. Check \(c.defaultName)'s PAFL on the mixer.")
        if let problem { fail(problem) }
        exit(on && off ? 0 : 1)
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
