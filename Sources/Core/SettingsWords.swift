import Foundation

/// What the settings say, both in the Mac's window and on the Raspberry Pi's page.
extension MixerModel {
    var mixerNote: String {
        self == .sq ? "The channel and fader law are on the SQ under Utility → General → MIDI."
            : "The CQ always uses MIDI channel 1. Leave the fader law on Automatic, which means audio taper on a CQ."
    }
    var stripsNote: String { stripsNote(followingMixer: false) }
    /// With the SQ's own layers, the note above them says what REC does.
    func stripsNote(followingMixer: Bool) -> String {
        "A name and colour belong to the channel, so they follow it to every layer. The display shows 7 characters. " + (followingMixer ? "" : "REC 1–8 pick the layer. ")
            + (selects ? "SELECT selects the channel on the \(name). Hold it for half a second to put that bus's sends on the faders, with its master on the LR strip; hold it again for the main mix."
                : "SELECT puts that bus's sends on the faders, with its master on the LR strip; press it again for the main mix.")
    }
    var readNamesTitle: String { self == .sq ? "Read channel names and colours from the SQ" : "Use the CQ's names, meters, solo and channel settings" }
    var readNamesNote: String {
        "Uses the mixer's own protocol, which Allen & Heath doesn't document. Names you type here win."
            + (self == .sq ? "" : " While the Extender is plugged in, CQ MixPad can't connect from a computer. On an iPad it still can.")
    }
    var metersTitle: String { "Show the \(name)'s levels on the Extender's meters" }
    var metersNote: String {
        self == .sq ? "For inputs, auxes, FX returns and LR, before the fader. The Extender uses one of the mixer's app connections while it's plugged in, for this, solo, selecting and opening a channel."
            : "For inputs (before the fader), outputs, FX returns and LR."
    }
    var softKeysTitle: String { "SOLO buttons press the mixer's SoftKeys 1–\(softKeys)" }
    static let softKeysNote = "Left off, they solo (PAFL / Listen) the strip's channel. Check what your SoftKeys do before turning this on: one that recalls a scene would do it from a SOLO button."
}

extension Layout {
    static let keepLRTitle = "Always keep Master LR on strip 8 (banks of 7)"
    var keepLRNote: String {
        keepLROnStrip8 ? "Strip 8 is locked to Master LR on every layer (and becomes the bus master in Sends on Faders)."
            : "All 8 strips can be assigned independently on each layer."
    }
    static let followTitle = "Use SQ Layers"
    static let followNote = "The strips come from the SQ's own layers, set on it under Setup → Strip Assign. REC 1–6 pick layers A–F, and REC 7 and 8 go back and on along a layer. Pressing a layer key on the SQ moves the Extender too."
    static let followWaiting = "The SQ hasn't sent its layers yet. Until it does, the strips use the layers below."
    /// Standard layers and SELECT buttons again. Names, colours and the other choices stay.
    func restored(for m: MixerModel) -> Layout {
        var l = Layout.standard(m, keepLROnStrip8: keepLROnStrip8)
        l.labels = labels
        l.soloPressesSoftKeys = soloPressesSoftKeys
        l.followsMixer = followsMixer
        return l
    }
}
