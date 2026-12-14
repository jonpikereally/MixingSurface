import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// `MixingSurface --sq-watch <address> [minutes]`
///
/// Never changes the mixer. Prints every change made in MixPad, another app or on the
/// mixer: the message the mixer passes on, and what moved in its snapshot.
/// A run of messages for one control becomes one line with all its values.
/// The same lines go to a file in ~/Library/Logs on a Mac (channel names can be in it).
enum Watch {
    static func run(_ args: [String]) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let host = args.first else { print("Usage: MixingSurface --sq-watch <SQ address> [minutes, 30 if left out]"); exit(2) }
        let minutes = args.dropFirst().first.flatMap(Double.init) ?? 30
        let port = ProcessInfo.processInfo.environment["MS_PROBE_NATIVE_PORT"].flatMap(UInt16.init) ?? NativeReader.port
        let folder = ProcessInfo.processInfo.environment["MS_PROBE_FOLDER"] ?? Platform.log.deletingLastPathComponent().path
        let path = "\(folder)/MixingSurface-watch-\(Int(Date().timeIntervalSince1970)).txt"
        _ = FileManager.default.createFile(atPath: path, contents: nil)
        let file = FileHandle(forWritingAtPath: path)
        let began = Date()
        func say(_ s: String) {
            let line = String(format: "%6.1f  ", Date().timeIntervalSince(began)) + s
            print(line); file?.write(Data((line + "\n").utf8))
        }
        func hex(_ b: some Sequence<UInt8>) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

        // Messages for the same control, until it has been still for a moment.
        struct Burst { var first: [UInt8]; var values: [Int]; var count = 0; var last = Date() }
        var bursts: [[UInt8]: Burst] = [:], order: [[UInt8]] = []
        var baseline: MixerSnapshot?, previous: MixerSnapshot?, ended: String?
        var known: Set<UInt8> = [], connected = Date.distantFuture

        func title(_ b: [UInt8]) -> String {
            if let (c, _) = MixerSnapshot.solo(NativeFrame(kind: 0xF7, body: b)) { return "\(c.defaultName) solo" }
            if let (s, c, _) = MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: b), on: .sq) { return "\(c.defaultName) \(s.name)" }
            return "NEW, \(MixerModel.sq.channel(at: Int(b[3]))?.defaultName ?? String(format: "place %02X", b[3]))?"
        }
        func meaning(_ b: [UInt8], _ v: Int) -> String {
            guard let (s, _, _) = MixerSnapshot.changed(NativeFrame(kind: 0xF7, body: b), on: .sq) else { return "\(v)" }
            return "\(v)=\(s.words(v))"
        }
        func flush(_ now: Date) {
            for key in order {
                guard let b = bursts[key], now.timeIntervalSince(b.last) > 0.6 else { continue }
                bursts[key] = nil; order.removeAll { $0 == key }
                let shown = b.values.suffix(60).map { meaning(b.first, $0) }.joined(separator: " ")
                say("[\(hex(key))]  \(title(b.first)): \(shown)\(b.count > 1 ? "  (\(b.count) messages)" : "")")
            }
        }
        /// Where a byte of the snapshot is, in the terms of PROTOCOL.md.
        func spot(_ i: Int) -> String {
            if (884..<(884 + 126 * 336)).contains(i) { let n = i - 884; return String(format: "place %02X +%d", n / 336, n % 336) }
            if (43520..<(43520 + 120 * 300)).contains(i) { let n = i - 43520; return String(format: "sends %02X +%d", n / 300, n % 300) }
            return "byte \(i)"
        }

        let reader = NativeReader(.sq, host: host, port: port) { if case .failure(let e) = $0 { ended = "\(e.localizedDescription) \(e.details)" } }
        reader.keeps = true
        reader.onFrame = { f in
            guard f.kind == 0xF7, f.body.count == 7 else {
                // Kinds that only turn up after something was changed.
                if Date() < connected { known.insert(f.kind) }
                else if !known.contains(f.kind), f.kind != 0x04 { say(String(format: "message %02X, %d bytes: ", f.kind, f.body.count) + hex(f.body.prefix(48))) }
                return
            }
            let key = Array(f.body[0...4]), v = Int(f.body[5]) | Int(f.body[6]) << 8
            if bursts[key] == nil { bursts[key] = Burst(first: f.body, values: []); order.append(key) }
            bursts[key]?.count += 1
            bursts[key]?.last = Date()
            if bursts[key]?.values.last != v { bursts[key]?.values.append(v) }
        }
        reader.onSnapshot = { s in
            defer { previous = s }
            guard let base = baseline else {
                baseline = s; connected = Date().addingTimeInterval(2)
                say("Listening. Change one thing at a time in MixPad. Ctrl-C stops. This never changes the mixer.")
                return
            }
            // Wait until it's still, so a drag is one line.
            guard let p = previous, s.differences(from: p).isEmpty else { return }
            let d = s.differences(from: base)
            guard !d.isEmpty else { return }
            say("    snapshot: " + d.prefix(24).map { "\(spot($0)) " + String(format: "%02X->%02X", base.byte($0), s.byte($0)) }.joined(separator: ", ") + (d.count > 24 ? " and \(d.count - 24) more" : ""))
            baseline = s
        }
        reader.start()
        while ended == nil, Date().timeIntervalSince(began) < minutes * 60 {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
            flush(Date())
        }
        flush(.distantFuture)
        reader.cancel()
        say(ended.map { "Stopped: \($0)" } ?? "Stopped after \(Int(minutes)) minutes.")
        exit(ended == nil ? 0 : 1)
    }
}
