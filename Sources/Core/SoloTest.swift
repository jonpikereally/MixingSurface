import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// `MixingSurface --sq-solo-test <address> <channel id>`, such as `ip45`, or
/// `--cq-solo-test <address> <channel id>`, such as `ip8`.
///
/// Switches one channel's solo (PAFL / Listen) on for about three seconds and
/// off again. On an SQ a second connection listens for the mixer passing it on;
/// on a CQ the live solo bitmask arrives over UDP (packet 0A) on the same
/// connection.
enum SoloTest {
    static func run(_ m: MixerModel, _ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard args.count >= 2, let c = m.channel(args[1]), m.place(c) != nil else {
            print("Usage: MixingSurface --\(m.rawValue)-solo-test <\(m.name) address> <channel id, such as \(m == .sq ? "ip45" : "ip8")>"); exit(2)
        }
        let port = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        var snapshot: MixerSnapshot?, listening = false, problem: AppError?, told: [Bool] = [], live: Set<String>?, soloed = false
        let reader = NativeReader(m, host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        reader.keeps = true
        reader.onSnapshot = { snapshot = $0 }
        if m == .cq {
            reader.onMeter = { if let s = MixerSnapshot.cqSolos($0) { live = s; listening = true } }
        }
        let listener = NativeReader(.sq, host: args[0], port: port) { if case .failure(let e) = $0 { problem = e } }
        listener.keeps = true
        listener.onSnapshot = { _ in listening = true }
        listener.onFrame = { if let (who, on) = MixerSnapshot.solo($0), who == c { told.append(on) } }

        // Ctrl-C mid-test still switches it off.
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler {
            if soloed { reader.solo(c, false); wait(0.5) { false } }
            print("Stopped."); exit(1)
        }
        interrupt.resume()

        reader.start(); if m == .sq { listener.start() }
        wait(NativeReader.patience + 2) { (snapshot != nil && listening) || problem != nil }
        guard let snapshot, listening, problem == nil else { fail(problem) }
        let name = m.place(c).flatMap { snapshot.name($0).nonEmpty } ?? m.defaultName(c)
        if m == .cq, live?.contains(c.id) == true {
            reader.cancel()
            print("\(name) (\(m.defaultName(c))) is already soloed on the CQ; leaving it alone.")
            exit(1)
        }
        print("Connected. \(name) (\(m.defaultName(c))) solo ON for about 3 seconds.")
        told = []
        guard reader.solo(c, true) else { fail(problem) }
        if m == .cq {
            wait(3) { live?.contains(c.id) == true || problem != nil }
            guard live?.contains(c.id) == true else {
                reader.cancel()
                print("The CQ didn't report \(m.defaultName(c)) soloed in packet 0A. Nothing more was sent. Check it on the mixer.")
                if let problem { fail(problem) }
                exit(1)
            }
            soloed = true
            print("The CQ reports it's on (UDP 0A).")
            wait(3) { problem != nil }
            print("Solo OFF.")
            let sent = reader.solo(c, false)
            wait(3) { live?.contains(c.id) == false || problem != nil }
            let off = sent && live?.contains(c.id) == false
            soloed = !off
            reader.cancel()
            print(off ? "The CQ reports it's off (UDP 0A)." : "No word that it's off. Check \(m.defaultName(c))'s Listen on the mixer.")
            if let problem { fail(problem) }
            exit(off ? 0 : 1)
        }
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
        while Date() < end, !done() { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    private static func fail(_ e: AppError?) -> Never {
        print(e.map { "\($0.localizedDescription)\n\($0.details)" } ?? "No answer from the mixer.")
        exit(1)
    }
}
