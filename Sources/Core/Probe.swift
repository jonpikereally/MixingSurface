import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// `MixingSurface --sq-probe <address> [MIDI channel]`, or `--cq-probe <address>`
///
/// Checks the mixer's own protocol on a real one without changing anything. It
/// reads one snapshot, asks for the same levels and mutes over documented
/// MIDI, and compares them. What the mixer sent is saved for working out the
/// parts nobody has mapped (meters, colours). The file stays on this Mac.
enum Probe {
    static func run(_ m: MixerModel, _ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let host = args.first else { print("Usage: MixingSurface --\(m.rawValue)-probe <\(m.name) address>" + (m == .sq ? " [MIDI channel]" : "")); exit(2) }
        let channel = m.fixedMIDIChannel ?? args.dropFirst().first.flatMap(Int.init).flatMap { (1...16).contains($0) ? $0 : nil }        // nil: find it
        let stay = ProcessInfo.processInfo.environment["MS_PROBE_STAY"].flatMap(Double.init) ?? 8
        let nativePort = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        let midiPort = ProcessInfo.processInfo.environment["MS_PROBE_MIDI_PORT"].flatMap(UInt16.init) ?? MixerLink.port
        print("Reading only: nothing on the mixer will change.")

        var log = "", kinds: [String: Int] = [:], meters: [Int: Int] = [:], loudest: [Channel: Double] = [:], auxes: Int?
        let began = ProcessInfo.processInfo.systemUptime
        func save(_ what: String, _ b: [UInt8]) {
            log += String(format: "%.3f ", ProcessInfo.processInfo.systemUptime - began) + what + " " + b.map { String(format: "%02x", $0) }.joined() + "\n"
        }
        var outcome: Result<MixerSnapshot, AppError>?
        let reader = NativeReader(m, host: host, port: nativePort) { outcome = $0 }
        reader.stay = stay
        reader.onFrame = { f in
            kinds[String(format: "%02X (%d bytes)", f.kind, f.body.count), default: 0] += 1
            save(String(format: "tcp %02x", f.kind), f.body)
            if f.kind == 0x04, let s = MixerSnapshot(f.body, from: m) { auxes = s.auxes }
        }
        reader.onMeter = { p in
            meters[p.count, default: 0] += 1; save("udp", p)
            if let heard = MixerMeters(p, from: m) { for c in m.channels { if let db = heard.db(c, auxes: auxes) { loudest[c] = max(loudest[c] ?? db, db) } } }
        }
        reader.start()
        wait(NativeReader.patience + stay + 2) { outcome != nil }

        print("\nVersion bytes: " + reader.handshake.version.map { String(format: "%02X", $0) }.joined(separator: " "))
        print("Messages: " + (kinds.sorted { $0.key < $1.key }.map { "\($0.key) x\($0.value)" }.joined(separator: ", ").nonEmpty ?? "none"))
        print("Meter packets: " + (meters.sorted { $0.key < $1.key }.map { "\($0.value) of \($0.key) bytes" }.joined(separator: ", ").nonEmpty ?? "none"))
        let name = "MixingSurface-probe-\(Int(Date().timeIntervalSince1970)).txt"
        let folder = ProcessInfo.processInfo.environment["MS_PROBE_FOLDER"].map { URL(fileURLWithPath: $0) }
            ?? Platform.log.deletingLastPathComponent()
        let file = folder.appendingPathComponent(name)
        do { try log.write(to: file, atomically: false, encoding: .utf8); print("Saved what the mixer sent: \(file.path)") }
        catch { print("Couldn't save what the mixer sent: \(error.localizedDescription)") }

        switch outcome {
        case .success(let s)?:
            print("\nNames and colours found:")
            for p in m.map.places { if let n = s.name(p).nonEmpty { print(String(format: "  %02X  ", p) + n.padding(toLength: 17, withPad: " ", startingAt: 0) + (s.colour(p).map { Layout.colours[$0] } ?? "")) } }
            let loud = loudest.filter { $0.value > -60 }.sorted { $0.value > $1.value }.prefix(12)
            if m == .sq { print("\nMix setup: " + (s.auxes.map { "\($0) auxes, \(12 - $0) groups" } ?? "not recognised, so aux meters stay dark")) }
            if m == .sq { print("Stereo pairs: " + (s.rightHalves.sorted().map { "\($0 - 1)/\($0)" }.joined(separator: ", ").nonEmpty ?? "none")) }
            print("Loudest levels heard\(m == .sq ? ", before the fader" : ""):" + (loud.isEmpty ? " nothing above -60 dB" : ""))
            for (c, db) in loud { print(String(format: "  %6.1f dB  ", db) + (m.place(c).flatMap { s.name($0).nonEmpty }.map { "\($0) (\(m.defaultName(c)))" } ?? m.defaultName(c))) }
            let ok = compare(s, m, host: host, port: midiPort, channel: channel)
            exit(ok ? 0 : 1)
        case .failure(let e)?: print("\n\(e.localizedDescription)\n\(e.details)\n\(e.code.hint)")
        case nil: print("\nNo answer.")
        }
        exit(1)
    }

    private static func wait(_ s: TimeInterval, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(s)
        while Date() < end, !done() { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    private static func compare(_ s: MixerSnapshot, _ m: MixerModel, host: String, port: UInt16, channel given: Int?) -> Bool {
        let channels = m.channels.filter { m.place($0) != nil }, level = Dictionary(uniqueKeysWithValues: channels.compactMap { c in m.level(c).map { (c, $0) } })
        var midi: [Param: Int] = [:], parser = MIDIParser(), channel = given ?? 1, reader = NRPNReader(channel: channel), up = false, problem: AppError?
        let link = MixerLink()
        link.onUp = { up = true }
        link.onProblem = { problem = $0 }
        link.onBytes = { parser.feed($0) { if let (p, v) = reader.read($0) { midi[p] = v } } }
        link.start(host: host, port: port)
        wait(8) { up || problem != nil }
        // Ask for one level on each MIDI channel until the mixer answers.
        if up, given == nil {
            for n in 1...16 where midi.isEmpty {
                channel = n; reader = NRPNReader(channel: n)
                link.send(NRPN.get(Channel.lr.level, channel: n), key: "find\(n)")
                wait(0.4) { !midi.isEmpty }
            }
            if !midi.isEmpty { print("\nThe SQ is on MIDI channel \(channel). Set the same one in Settings….") }
        }
        if up, !midi.isEmpty || given != nil { 
            // At the app's own pace, then once more for anything that got no answer.
            let all = channels.flatMap { [level[$0], m.mute($0)].compactMap { $0 } }
            for again in 0..<2 {
                let missing = all.filter { midi[$0] == nil }
                if missing.isEmpty { break }
                if again > 0 { print("Asking again for \(missing.count) values the mixer didn't answer.") }
                for i in stride(from: 0, to: missing.count, by: Controller.asksPerTick) {
                    for p in missing[i..<min(i + Controller.asksPerTick, missing.count)] { link.send(NRPN.get(p, channel: channel), key: "get\(p.number)") }
                    wait(0.05) { false }
                }
                wait(1) { all.allSatisfy { midi[$0] != nil } }
            }
        }
        link.stop()
        guard !midi.isEmpty else {
            print("\nCouldn't compare with MIDI: " + (problem.map { "\($0.code.summary) \($0.details)" } ?? given.map { "no answer on MIDI channel \($0)." } ?? "no answer on any MIDI channel."))
            return false
        }
        let law = m.findsLaw ? Levels.detect(channels.compactMap { level[$0].flatMap { midi[$0] } }) ?? .audio : .audio
        var same = 0, wrong: [String] = [], missing = 0
        for c in channels {
            guard let at = m.place(c), let l = level[c].flatMap({ midi[$0] }), let off = midi[m.mute(c)] else { missing += 1; continue }
            let a = s.db(at), b = Levels.db(raw: l, law: law)
            // Quiet levels are coarse over MIDI, so anything under -60 only has to be under -60 in both.
            if (abs(a - b) <= 1 || (a < -60 && b < -60)) && s.muted(at) == (off != 0) { same += 1 }
            else { wrong.append("  \(m.defaultName(c)): own protocol \(Levels.text(db: a)) dB\(s.muted(at) ? " muted" : ""), MIDI \(Levels.text(db: b)) dB\(off != 0 ? " muted" : "")") }
        }
        print("\nLevels and mutes compared with MIDI (\(law) taper): \(same) of \(channels.count) match" + (missing > 0 ? ", \(missing) unanswered" : ""))
        wrong.forEach { print($0) }
        let silent = channels.filter { level[$0].flatMap { midi[$0] } == nil || midi[m.mute($0)] == nil }.map(m.defaultName)
        if !silent.isEmpty { print("No answer over MIDI for: " + silent.joined(separator: ", ") + "\n(That's normal for the right half of a stereo pair, and for auxes the mixer isn't set up to have.)") }
        if m == .sq {
            let quiet = Set((1...24).map { $0 * 2 }.filter { level[.input($0)].flatMap { midi[$0] } == nil })
            let odd = quiet.symmetricDifference(s.rightHalves).sorted().map { m.defaultName(.input($0)) }
            print(odd.isEmpty ? "Stereo pairs agree with MIDI." : "Stereo pairs DON'T agree with MIDI: " + odd.joined(separator: ", "))
        }
        return wrong.isEmpty && same > 0
    }
}
