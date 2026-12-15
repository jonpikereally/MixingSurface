import Foundation

/// The mixer families the app can talk to. Both use NRPN over TCP port 51325,
/// and the CQ's parameter numbers are a subset of the SQ's, so `Channel` holds
/// the numbers and this holds what each family has and does differently.
///
/// CQ source: Allen & Heath "CQ MIDI Protocol", firmware V1.2, Issue 4.
/// Tests/cq_params.txt lists every number in its tables, and the tests compare
/// the app with it.
/// What Format offers. The SQ is there twice because an SQ-Rack has no faders
/// or layer keys, so the app may move its layer to select a channel
/// (`Controller.sqIsRack`). Both speak the same, and nothing either says tells
/// them apart (PROTOCOL.md), so the setup says which.
enum MixerFormat: String, CaseIterable {
    case sq, sqRack = "sqrack", cq
    var model: MixerModel { self == .cq ? .cq : .sq }
    var title: String { self == .sqRack ? "SQ-Rack" : model.models }
}

enum MixerModel: String, CaseIterable, Codable {
    case sq, cq

    var name: String { self == .sq ? "SQ" : "CQ" }
    var models: String { self == .sq ? "SQ (SQ-5, SQ-6, SQ-7)" : "CQ (CQ-12T, CQ-18T, CQ-20B)" }

    /// The CQ always uses MIDI channel 1; the SQ's is a setting.
    var fixedMIDIChannel: Int? { self == .sq ? nil : 1 }

    /// What "Automatic" starts from, and whether it may change its mind. The
    /// CQ document has one level table, the audio one. Audio numbers are lower
    /// for the same dB, so staying on it can only come out quieter.
    var findsLaw: Bool { self == .sq }

    /// 3F 7F on the SQ, 40 00 on the CQ.
    var panCentre: Int { self == .sq ? 0x1FFF : 0x2000 }

    /// Whether an app can select a channel on the mixer. Nobody has seen a CQ do it.
    var selects: Bool { self == .sq }

    /// How many SoftKeys the document lists.
    var softKeys: Int { self == .sq ? 8 : 3 }

    var channels: [Channel] { self == .sq ? Self.sqChannels : Self.cqChannels }
    var buses: [Bus] { self == .sq ? Self.sqBuses : Self.cqBuses }

    private static let sqBuses: [Bus] = (1...12).map { .aux($0) } + (1...4).map { .fx($0) }
    private static let cqBuses: [Bus] = (1...6).map { .aux($0) } + (1...4).map { .fx($0) }
    private static let sqChannels: [Channel] =
        (1...48).map { .input($0) } + (1...12).map { .group($0) } + (1...8).map { .fxReturn($0) }
        + [.lr] + (1...12).map { .aux($0) } + (1...4).map { .fxSend($0) }
        + (1...3).map { .matrix($0) } + (1...8).map { .dca($0) }
    private static let cqChannels: [Channel] =
        (1...16).map { .input($0) } + [.stereo(1), .stereo(2), .usb, .bluetooth] + (1...4).map { .fxReturn($0) }
        + [.lr] + (1...6).map { .aux($0) } + (1...4).map { .fxSend($0) } + (1...4).map { .dca($0) }

    /// Nil when this mixer has no such channel, for instance in a layout file.
    func channel(_ id: String) -> Channel? { channels.first { $0.id == id } }
    func bus(_ id: String) -> Bus? { buses.first { $0.id == id } }

    /// What a strip says until it's named. 7 characters at most.
    func defaultName(_ c: Channel) -> String {
        guard self == .cq else { return c.defaultName }
        switch c {
        case .aux(let n): return "Out \(n)"
        case .fxReturn(let n): return "FX \(n)"
        case .fxSend(let n): return "FXIn \(n)"
        default: return c.defaultName
        }
    }

    func busName(_ b: Bus) -> String {
        if case .fx(let n) = b { return "FX \(n)" }
        return defaultName(b.master)
    }

    func mute(_ c: Channel) -> Param {
        // A CQ FX unit has one mute, numbered like the SQ's FX send mutes.
        if self == .cq, case .fxReturn(let n) = c { return Channel.fxSend(n).mute }
        return c.mute
    }

    /// The fader: the channel's main level, or its send to a bus.
    func level(_ c: Channel, to bus: Bus? = nil) -> Param? {
        guard let bus else { return c.level }
        if self == .cq, case .fxReturn(let n) = c, case .fx(n) = bus { return nil }     // no FX unit feeds itself
        return c.send(to: bus)
    }

    func pan(_ c: Channel, to bus: Bus? = nil) -> Param? {
        guard self == .cq else { return bus.map { c.pan(to: $0) } ?? c.pan }
        guard c.isSource else { return nil }                        // the CQ lists no balance for outputs
        guard let bus else { return c.pan }
        // Pan only exists on stereo outputs, and uses the odd one's number.
        guard case .aux(let n) = bus, n % 2 == 1 else { return nil }
        return c.pan(to: bus)
    }
}
