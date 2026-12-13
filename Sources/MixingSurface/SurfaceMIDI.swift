import CoreMIDI
import Foundation

extension Timer {
    /// Repeating timer that keeps running while a menu or an alert is open.
    static func common(_ interval: TimeInterval, _ tick: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: interval, repeats: true) { _ in tick() }
        t.tolerance = interval / 4
        RunLoop.main.add(t, forMode: .common)
        return t
    }
}

/// Runs `work` from the main run loop instead of a main-queue block. An alert
/// shown inside a DispatchQueue.main block holds up every other one, which
/// here would freeze the faders until it was closed.
func outsideMainQueue(_ work: @escaping () -> Void) {
    RunLoop.main.perform(inModes: [.common], block: work)
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

/// CoreMIDI connection to the X-Touch Extender over USB.
final class SurfaceMIDI {
    var onBytes: ([UInt8]) -> Void = { _ in }
    var onConnectionChange: () -> Void = {}
    var onSendError: (AppError) -> Void = { _ in }

    /// Use the port with exactly this name; nil finds the Extender by itself.
    var exactName: String? { didSet { if exactName != oldValue, client != 0 { rescan() } } }
    private(set) var portName: String?
    var isConnected: Bool { destination != 0 && source != 0 }

    private var client = MIDIClientRef(), inPort = MIDIPortRef(), outPort = MIDIPortRef()
    private var destination = MIDIEndpointRef(), source = MIDIEndpointRef()
    private var outbox = Outbox()
    private var pump: Timer?

    func start() throws {
        var status = MIDIClientCreateWithBlock("MixingSurface" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.rescan() }
        }
        guard status == noErr else { throw AppError(.midiFailed, "MIDIClientCreate \(status)") }
        status = MIDIOutputPortCreate(client, "MixingSurface out" as CFString, &outPort)
        guard status == noErr else { throw AppError(.midiFailed, "MIDIOutputPortCreate \(status)") }
        status = MIDIInputPortCreateWithProtocol(client, "MixingSurface in" as CFString, ._1_0, &inPort) { [weak self] list, _ in
            var bytes: [UInt8] = []
            for packet in list.unsafeSequence() { bytes += SurfaceMIDI.bytes(fromUMP: Array(packet.words())) }
            if !bytes.isEmpty { DispatchQueue.main.async { self?.onBytes(bytes) } }
        }
        guard status == noErr else { throw AppError(.midiFailed, "MIDIInputPortCreate \(status)") }
        rescan()
    }

    /// MIDI 1.0 Universal MIDI Packets back to plain bytes.
    static func bytes(fromUMP words: [UInt32]) -> [UInt8] {
        var out: [UInt8] = [], i = 0
        while i < words.count {
            let w = words[i]
            switch w >> 28 {
            case 1:
                out.append(UInt8((w >> 16) & 0xFF)); i += 1
            case 2:
                let status = UInt8((w >> 16) & 0xFF)
                out += [status, UInt8((w >> 8) & 0x7F)]
                if status & 0xE0 != 0xC0 { out.append(UInt8(w & 0x7F)) }
                i += 1
            case 3:
                guard i + 1 < words.count else { return out }
                let w2 = words[i + 1], form = (w >> 20) & 0xF, n = Int((w >> 16) & 0xF)
                let data = [w >> 8, w, w2 >> 24, w2 >> 16, w2 >> 8, w2].map { UInt8($0 & 0x7F) }
                if form == 0 || form == 1 { out.append(0xF0) }
                out += data.prefix(min(n, 6))
                if form == 0 || form == 3 { out.append(0xF7) }
                i += 2
            default:
                i += [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4][Int(w >> 28)]   // words per UMP type
            }
        }
        return out
    }

    static func endpoints(sources: Bool) -> [MIDIEndpointRef] {
        let n = sources ? MIDIGetNumberOfSources() : MIDIGetNumberOfDestinations()
        return (0..<n).map { sources ? MIDIGetSource($0) : MIDIGetDestination($0) }
    }
    static func name(_ ep: MIDIEndpointRef) -> String {
        var s: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &s) == noErr else { return "?" }
        return (s?.takeRetainedValue() as String?) ?? "?"
    }
    /// Ports that go both ways, which is what a control surface needs.
    static func portNames() -> [String] {
        let outs = Set(endpoints(sources: false).map(name))
        return Array(Set(endpoints(sources: true).map(name)).intersection(outs)).sorted()
    }

    /// Picks the Extender from the port names. An X-Touch main unit also has
    /// "X-Touch" in its name, so one that says Ext wins.
    static func pick(_ names: [String]) -> String? {
        let plain = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let touches = names.filter { plain($0).contains("xtouch") }
        return touches.first { plain($0).contains("ext") } ?? touches.first
    }

    func rescan() {
        let names = Self.portNames()
        let wanted = exactName ?? Self.pick(names)
        let dest = wanted.flatMap { w in Self.endpoints(sources: false).first { Self.name($0) == w } } ?? 0
        let src = wanted.flatMap { w in Self.endpoints(sources: true).first { Self.name($0) == w } } ?? 0
        guard dest != destination || src != source else { return }
        if source != 0 { MIDIPortDisconnectSource(inPort, source) }
        source = 0; destination = 0; portName = nil
        outbox.clear()
        if dest != 0, src != 0 {
            let status = MIDIPortConnectSource(inPort, src, nil)
            if status == noErr { source = src; destination = dest; portName = wanted }
            else { onSendError(AppError(.extenderSendFailed, "MIDIPortConnectSource \(status)")) }
        }
        onConnectionChange()
    }

    /// Menu "Reconnect".
    func reconnect() {
        if source != 0 { MIDIPortDisconnectSource(inPort, source) }
        let was = isConnected
        source = 0; destination = 0; portName = nil
        outbox.clear()
        if was { onConnectionChange() }
        rescan()
    }

    func send(_ bytes: [UInt8], key: String) {
        guard isConnected else { return }
        outbox.add(bytes, key: key)
        if pump == nil {
            sendSome()
            pump = Timer.common(0.005) { [weak self] in self?.sendSome() }
        }
    }

    private func sendSome() {
        guard !outbox.isEmpty, isConnected else { pump?.invalidate(); pump = nil; return }
        for m in outbox.take(6) { sendNow(m) }
    }

    func sendNow(_ bytes: [UInt8]) {
        guard destination != 0, bytes.count <= 256 else { return }
        let size = 1024
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: MIDIPacketList.self)
        let first = MIDIPacketListInit(list)
        _ = MIDIPacketListAdd(list, size, first, 0, bytes.count, bytes)
        let status = MIDISend(outPort, destination, list)
        if status != noErr { onSendError(AppError(.extenderSendFailed, "MIDISend \(status) to \(portName ?? "?")")) }
    }
}
