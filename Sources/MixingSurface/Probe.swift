import Foundation

/// `MixingSurface --sq-probe <address> [MIDI channel]`
///
/// Checks the SQ's own protocol on a real mixer without changing anything. It
/// reads one snapshot, asks for the same levels and mutes over documented
/// MIDI, and compares them. What the mixer sent is saved for working out the
/// parts nobody has mapped (meters, colours). The file stays on this Mac.
enum Probe {
    static func run(_ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let host = args.first else { print("Usage: MixingSurface --sq-probe <SQ address> [MIDI channel]"); exit(2) }
        let channel = args.dropFirst().first.flatMap(Int.init).flatMap { (1...16).contains($0) ? $0 : nil } ?? 1
        let stay = ProcessInfo.processInfo.environment["MS_PROBE_STAY"].flatMap(Double.init) ?? 8
        let nativePort = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        let midiPort = ProcessInfo.processInfo.environment["MS_PROBE_MIDI_PORT"].flatMap(UInt16.init) ?? MixerLink.port
        print("Reading only: nothing on the mixer will change.")

        var log = "", kinds: [String: Int] = [:], meters: [Int: Int] = [:]
        let began = ProcessInfo.processInfo.systemUptime
        func save(_ what: String, _ b: [UInt8]) {
            log += String(format: "%.3f ", ProcessInfo.processInfo.systemUptime - began) + what + " " + b.map { String(format: "%02x", $0) }.joined() + "\n"
        }
        var outcome: Result<SQSnapshot, AppError>?
        let reader = NativeReader(host: host, port: nativePort) { outcome = $0 }
        reader.stay = stay
        reader.onFrame = { f in
            kinds[String(format: "%02X (%d bytes)", f.kind, f.body.count), default: 0] += 1
            save(String(format: "tcp %02x", f.kind), f.body)
        }
        reader.onMeter = { meters[$0.count, default: 0] += 1; save("udp", $0) }
        reader.start()
        wait(NativeReader.patience + stay + 2) { outcome != nil }

        print("\nVersion bytes: " + reader.handshake.version.map { String(format: "%02X", $0) }.joined(separator: " "))
        print("Messages: " + (kinds.sorted { $0.key < $1.key }.map { "\($0.key) x\($0.value)" }.joined(separator: ", ").nonEmpty ?? "none"))
        print("Meter packets: " + (meters.sorted { $0.key < $1.key }.map { "\($0.value) of \($0.key) bytes" }.joined(separator: ", ").nonEmpty ?? "none"))
        let name = "MixingSurface-probe-\(Int(Date().timeIntervalSince1970)).txt"
        let folder = ProcessInfo.processInfo.environment["MS_PROBE_FOLDER"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        let file = folder.appendingPathComponent(name)
        do { try log.write(to: file, atomically: false, encoding: .utf8); print("Saved what the mixer sent: \(file.path)") }
        catch { print("Couldn't save what the mixer sent: \(error.localizedDescription)") }

        switch outcome {
        case .success(let s)?:
            print("\nNames found:")
            for p in SQSnapshot.places { if let n = s.name(p).nonEmpty { print(String(format: "  %02X  ", p) + n) } }
            let ok = compare(s, host: host, port: midiPort, channel: channel)
            exit(ok ? 0 : 1)
        case .failure(let e)?: print("\n\(e.localizedDescription)\n\(e.details)\n\(e.code.hint)")
        case nil: print("\nNo answer.")
        }
        exit(1)
    }

    private static func wait(_ s: TimeInterval, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    private static func compare(_ s: SQSnapshot, host: String, port: UInt16, channel: Int) -> Bool {
        let channels = MixerModel.sq.channels.filter { SQSnapshot.place($0) != nil }
        var midi: [Param: Int] = [:], parser = MIDIParser(), reader = NRPNReader(channel: channel), up = false, problem: AppError?
        let link = MixerLink()
        link.onUp = { up = true }
        link.onProblem = { problem = $0 }
        link.onBytes = { parser.feed($0) { if let (p, v) = reader.read($0) { midi[p] = v } } }
        link.start(host: host, port: port)
        wait(8) { up || problem != nil }
        for c in channels { for p in [c.level, c.mute] { link.send(NRPN.get(p, channel: channel), key: "get\(p.number)") } }
        wait(4) { midi.count >= channels.count * 2 }
        link.stop()
        guard !midi.isEmpty else {
            print("\nCouldn't compare with MIDI: " + (problem.map { "\($0.code.summary) \($0.details)" } ?? "no answer on MIDI channel \(channel)."))
            return false
        }
        let law = Levels.detect(channels.compactMap { midi[$0.level] }) ?? .audio
        var same = 0, wrong: [String] = [], missing = 0
        for c in channels {
            guard let at = SQSnapshot.place(c), let l = midi[c.level], let m = midi[c.mute] else { missing += 1; continue }
            let a = s.db(at), b = Levels.db(raw: l, law: law)
            // Quiet levels are coarse over MIDI, so anything under -60 only has to be under -60 in both.
            if (abs(a - b) <= 1 || (a < -60 && b < -60)) && s.muted(at) == (m != 0) { same += 1 }
            else { wrong.append("  \(c.defaultName): own protocol \(Levels.text(db: a)) dB\(s.muted(at) ? " muted" : ""), MIDI \(Levels.text(db: b)) dB\(m != 0 ? " muted" : "")") }
        }
        print("\nLevels and mutes compared with MIDI (\(law) taper): \(same) of \(channels.count) match" + (missing > 0 ? ", \(missing) unanswered" : ""))
        wrong.forEach { print($0) }
        return wrong.isEmpty && missing == 0
    }
}
