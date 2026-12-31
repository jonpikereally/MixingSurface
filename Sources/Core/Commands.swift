import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

//   MixingSurface --print-error-list   every error code, as ERRORS.md rows
//   MixingSurface --find               the mixers on the network; changes nothing
//   MixingSurface --ports              MIDI ports, and which one looks like the Extender
//   MixingSurface --sq-probe <address>  check the mixer's own protocol; reads only (--cq-probe for a CQ, --dmix-probe for a dMix 128)
//   MixingSurface --sq-solo-test <address> <channel id>  switches one solo on and off again (--cq-solo-test for a CQ)
//   MixingSurface --sq-control-test <address> <channel id> <control>...  moves each setting and puts it back (--cq-control-test for a CQ)
//   MixingSurface --sq-select-test <address> <channel id>  selects one channel, as its Sel key would
//   MixingSurface --sq-watch <address> [minutes]  prints what others change on the SQ; only listens
//   MixingSurface --monitor            print what the Extender sends (Ctrl-C to stop)
enum Commands {
    /// Does what was asked and exits, or returns if it wasn't asked for anything.
    static func run(_ arguments: [String]) {
        if arguments.contains("--print-error-list") {
            for c in ErrorCode.allCases { print("| \(c.rawValue) | \(c.summary) | \(c.hint) |") }
            exit(0)
        }
        if arguments.contains("--ports") {
            let names = SurfaceMIDI.portNames(), pick = SurfaceMIDI.pick(names)
            print(names.isEmpty ? "No MIDI ports." : names.map { $0 == pick ? "\($0)   <- would use this one" : $0 }.joined(separator: "\n"))
            exit(0)
        }
        if arguments.contains("--find") {
            let f = MixerFinder()
            f.search()
            while f.searching { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
            for m in f.found { print("\(m.model.name)  \(m.title)") }
            if let p = f.problem { print("\(p.localizedDescription) \(p.details)"); exit(1) }
            if f.found.isEmpty { print("No mixers answered.") }
            exit(0)
        }
        if arguments.contains("--monitor") { Monitor.run() }
        if let i = arguments.firstIndex(of: "--sq-solo-test") { SoloTest.run(.sq, Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--cq-solo-test") { SoloTest.run(.cq, Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--sq-select-test") { SelectTest.run(Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--sq-watch") { Watch.run(Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--sq-control-test") { ControlTest.run(.sq, Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--cq-control-test") { ControlTest.run(.cq, Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--sq-probe") { Probe.run(.sq, Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--cq-probe") { Probe.run(.cq, Array(arguments.dropFirst(i + 1))) }
        if let i = arguments.firstIndex(of: "--dmix-probe") { DMixProbe.run(Array(arguments.dropFirst(i + 1))) }
    }
}

enum Monitor {
    static func run() -> Never {
        let s = SurfaceMIDI()
        var parser = MIDIParser()
        s.onConnectionChange = { print(s.portName.map { "Listening to \($0)" } ?? "Extender not connected") }
        s.onBytes = { b in
            parser.feed(b) { m in
                let h = m.map { String(format: "%02X", $0) }.joined(separator: " ")
                print(h, MCU.decode(m).map { "  \($0)" } ?? "  (not used)")
            }
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        do { try s.start() } catch { print(error.localizedDescription); exit(1) }
        if !s.isConnected { print("No X-Touch found. Ports: \(SurfaceMIDI.portNames())") }
        RunLoop.main.run()
        exit(0)
    }
}
