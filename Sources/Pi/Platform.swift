import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// What differs between the Raspberry Pi and the Mac app. Sources/Mac has the other one.
enum Platform {
    static let computer = "Raspberry Pi", system = "Linux"
    /// Settings and layers. systemd makes this folder and gives it to the service.
    static var data: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["MS_FOLDER"] ?? "/var/lib/mixingsurface", isDirectory: true)
    }
    /// Only its folder is used, by the probes. Everyday lines go to the journal.
    static var log: URL { data.appendingPathComponent("MixingSurface.log") }

    /// Where the settings page is, by this computer's own name on the network.
    static func address(port: UInt16) -> String {
        var b = [CChar](repeating: 0, count: 256)
        let name = gethostname(&b, b.count - 1) == 0 ? String(cString: b).split(separator: ".").first.map(String.init) : nil
        return "http://\(name ?? "mixingsurface").local" + (port == 80 ? "" : ":\(port)")
    }

    /// The shared words talk about a Mac, its menu and its folders.
    static func useOwnWords() {
        ErrorCode.wording = [
            .noAddress: (nil, "On the settings page, choose SQ, SQ-Rack, CQ or dMix 128, then tap Find mixers and pick yours. If it isn't listed, type the address on the mixer's network settings screen."),
            .mixerUnreachable: (nil, "Check that the mixer is on and that the Raspberry Pi is on the same network. The mixer's address may have changed: on the settings page, tap Find mixers and pick it again. It keeps trying."),
            .mixerSilent: (nil, "On the settings page, check that the right kind of mixer is chosen (SQ, SQ-Rack, CQ or dMix 128). On an SQ, the MIDI channel must match too (Utility → General → MIDI). It keeps trying."),
            .badAddress: (nil, "Use four numbers with dots, such as 192.168.1.60, or tap Find mixers on the settings page."),
            .mixerBusy: (nil, "Another app or device may be using the mixer's MIDI connection over the network; a CQ allows only one. Quit it, then tap Reconnect on the settings page. Otherwise the Raspberry Pi tries again every 15 seconds."),
            .namesNotRead: (nil, "The faders still work. Close MixPad on any device that doesn't need it, then tap Reconnect on the settings page, or type the names there."),
            .namesUnknownFormat: (nil, "The faders still work. Type the names on the settings page, and turn off reading names there."),
            .mixerTaken: (nil, "The faders still work. Quit CQ MixPad on any computer: a CQ takes only one app like it at a time. CQ MixPad on an iPad can stay open. The Raspberry Pi tries again every 30 seconds, or turn off “Use the CQ's names…” on the settings page."),
            .offNetwork: ("The mixer's address isn't on the Raspberry Pi's network.", "Turn DHCP back on at the mixer, or give it a fixed address in the Raspberry Pi's range with the same subnet mask, then type it on the settings page."),
            .searchFailed: (nil, "Check that the Raspberry Pi is on the mixer's network, by cable or Wi-Fi. Or type the mixer's address."),
            .midiFailed: ("Couldn't use the Raspberry Pi's MIDI ports.", "Check that the service's user is in the “audio” group, then restart the Raspberry Pi."),
            .extenderNotFound: ("The X-Touch Extender isn't connected to the Raspberry Pi.", "Switch the Extender on, connect it by USB, and check it's in MC mode with the USB interface (hold SELECT on channel 1 while switching it on). If it has an unusual name, pick it under Extender port on the settings page."),
            .extenderSendFailed: (nil, "Unplug the Extender's USB cable and plug it back in."),
            .extenderBadAddress: (nil, "Use four numbers with dots, such as 192.168.1.70. The Extender shows its address on its displays while it waits for a connection."),
            .extenderNoAnswer: (nil, "Check that the Extender is on, and that its address is still the one it shows on its displays while it waits. Hold SELECT on channel 1 while switching it on, and check it's set to MC, Network and SLAVE. It keeps trying."),
            .pageNotStarted: (nil, "The faders still work. Another program is probably using the page's port: restart the Raspberry Pi. MixingSurface tries again every 30 seconds."),
            .changeRefused: (nil, "The page was out of date, Show Lock is on, or another device changed the mixer at the same time. The page has been brought up to date, so try again."),
            .pageNoAnswer: (nil, "The faders may still work. Check that this phone or computer is on the Raspberry Pi's network, and that the Raspberry Pi is on. The page keeps trying."),
            .layoutUnreadable: (nil, "The old file was kept, with “unreadable” in its name, in \(data.path). Set the layers up again on the settings page."),
            .layoutNotSaved: (nil, "Check that the memory card isn't full or write-protected, then change something on the settings page to save again."),
            .settingsUnreadable: (nil, "The old file was kept, with “unreadable” in its name, in \(data.path). Choose the mixer again on the settings page."),
            .settingsNotSaved: (nil, "Check that the memory card isn't full or write-protected, then change the setting again."),
            .unexpected: (nil, "Restart the Raspberry Pi. If it keeps happening, copy the details and ask for help."),
        ]
    }
}
