import Foundation

/// What the settings say, both in the Mac's window and on the Raspberry Pi's page.
extension MixerModel {
    var mixerNote: String {
        self == .sq ? "The channel and fader law are on the SQ under Utility → General → MIDI."
            : "The CQ always uses MIDI channel 1. Leave the fader law on Automatic, which means audio taper on a CQ."
    }
    var stripsNote: String { stripsNote(followingMixer: false) }
    /// What the buttons do is under Buttons and Knobs.
    func stripsNote(followingMixer: Bool) -> String {
        "A name and colour belong to the channel, so they follow it to every layer. The display shows 7 characters. "
            + "A strip's sends bus is the same on every layer. Putting it on the faders shows each strip's send to it, with its master on the LR strip; doing it again goes back to the main mix."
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
    static let followNote = "The strips come from the SQ's own layers, set on it under Setup → Strip Assign. Picking the layer (REC, unless changed under Buttons and Knobs) goes to A–F on strips 1–6, and back and on along a layer on 7 and 8. Pressing a layer key on the SQ moves the Extender too. REC 7 and 8 together copy these layers into this app's own (Steal SQ Layers)."
    static let followWaiting = "The SQ hasn't sent its layers yet. Until it does, the strips use the layers below."
    /// Standard layers and sends buses again. Names, colours and the other choices stay.
    func restored(for m: MixerModel) -> Layout {
        var l = Layout.standard(m, keepLROnStrip8: keepLROnStrip8)
        l.labels = labels
        l.soloPressesSoftKeys = soloPressesSoftKeys
        l.followsMixer = followsMixer
        l.jobs = jobs
        l.pages = pages
        return l
    }
}

extension MixerFormat {
    /// Under the mixer's own settings.
    var note: String {
        model.mixerNote + (self == .sqRack ? " With no faders to move, SELECT moves the rack to the layer the channel is on, then selects it. "
            + "Choose SQ (SQ-5, SQ-6, SQ-7) for an SQ with faders: its layer isn't changed, so it selects only channels on the layer it's showing." : "")
    }
}
