import Foundation

/// Every failure a user can run into has a stable code, so it can be looked up
/// on the error list (ERRORS.md) or pasted into an LLM. Add new codes here and
/// to ERRORS.md together. Codes are never reused or renumbered.
enum ErrorCode: String, CaseIterable {
    // 1xx — updates
    case noUpdateSource = "MS-101"
    case badUpdateSource = "MS-102"
    case updateSourceUnreachable = "MS-103"
    case updateServerError = "MS-104"
    case updateInfoMalformed = "MS-105"
    case updateDownloadFailed = "MS-106"
    case updateUnpackFailed = "MS-107"
    case updateMissingApp = "MS-108"
    case updateWrongApp = "MS-109"
    case updateDamagedApp = "MS-110"
    case updateInstallerFailed = "MS-111"
    case updateSwapFailed = "MS-112"
    case updateStale = "MS-113"
    // 2xx — the mixer
    case noAddress = "MS-201"
    case mixerUnreachable = "MS-202"
    case mixerSilent = "MS-203"
    case badAddress = "MS-204"
    case localNetworkDenied = "MS-205"
    case mixerBusy = "MS-206"
    case namesNotRead = "MS-207"
    case namesUnknownFormat = "MS-208"
    case mixerTaken = "MS-209"
    case searchFailed = "MS-210"
    case offNetwork = "MS-211"
    // 3xx — the X-Touch Extender
    case midiFailed = "MS-301"
    case extenderNotFound = "MS-302"
    case extenderSendFailed = "MS-303"
    case extenderBadAddress = "MS-304"
    case extenderNoAnswer = "MS-305"
    // 4xx — the Raspberry Pi's settings page & Personal Mix
    case pageNotStarted = "MS-401"
    case changeRefused = "MS-402"
    case pageNoAnswer = "MS-403"
    case pinRequired = "MS-404"
    // 5xx — saved data
    case layoutUnreadable = "MS-501"
    case layoutNotSaved = "MS-502"
    case settingsUnreadable = "MS-503"
    case settingsNotSaved = "MS-504"
    case configurationNotSaved = "MS-505"
    case configurationUnreadable = "MS-506"
    case personalMixNotSaved = "MS-507"
    case personalMixUnreadable = "MS-508"
    // 6xx — the installer script (release.sh)
    // 9xx — anything else
    case unexpected = "MS-999"

    /// What another platform says instead, where the Mac's words would be wrong there.
    static var wording: [ErrorCode: (summary: String?, hint: String?)] = [:]
    var summary: String { Self.wording[self]?.summary ?? macSummary }
    var hint: String { Self.wording[self]?.hint ?? macHint }

    private var macSummary: String {
        switch self {
        case .noUpdateSource: return "No update source is set."
        case .badUpdateSource: return "The update source isn't a web link or a file path."
        case .updateSourceUnreachable: return "Couldn't reach the update source."
        case .updateServerError: return "The update server returned an error."
        case .updateInfoMalformed: return "The update information is damaged or in the wrong format."
        case .updateDownloadFailed: return "Couldn't download the update."
        case .updateUnpackFailed: return "Couldn't unpack the downloaded update."
        case .updateMissingApp: return "The downloaded update doesn't contain MixingSurface."
        case .updateWrongApp: return "The downloaded update is a different app."
        case .updateDamagedApp: return "The downloaded update is damaged."
        case .updateInstallerFailed: return "Couldn't start installing the update."
        case .updateSwapFailed: return "Installing the update failed, so the previous version was kept."
        case .updateStale: return "The download was an older version than the update announced, so nothing was installed."
        case .noAddress: return "No mixer address is set yet."
        case .mixerUnreachable: return "Can't connect to the mixer."
        case .mixerSilent: return "The mixer is connected but isn't answering."
        case .badAddress: return "The mixer address isn't a valid IP address."
        case .localNetworkDenied: return "macOS is blocking MixingSurface from the local network."
        case .mixerBusy: return "The mixer keeps closing the connection."
        case .namesNotRead: return "Couldn't read the channel names or settings from the mixer."
        case .namesUnknownFormat: return "This mixer's firmware isn't one MixingSurface can read names and settings from."
        case .mixerTaken: return "Another app has the CQ, so its names and settings can't be read."
        case .searchFailed: return "Couldn't search the network for mixers."
        case .offNetwork: return "The mixer's address isn't on this Mac's network."
        case .midiFailed: return "Couldn't start CoreMIDI."
        case .extenderNotFound: return "The X-Touch Extender isn't connected to this Mac."
        case .extenderSendFailed: return "Sending a message to the X-Touch Extender failed."
        case .extenderBadAddress: return "The X-Touch Extender's network address is missing or isn't valid."
        case .extenderNoAnswer: return "The X-Touch Extender doesn't answer over the network."
        case .pageNotStarted: return "The settings page couldn't start."
        case .changeRefused: return "That change wasn't made."
        case .pageNoAnswer: return "The settings page can't reach the Raspberry Pi."
        case .pinRequired: return "A PIN is required, or the PIN wasn't right."
        case .layoutUnreadable: return "The saved layout couldn't be read, so the standard layout is in use."
        case .layoutNotSaved: return "The layout couldn't be saved."
        case .settingsUnreadable: return "The saved settings couldn't be read, so MixingSurface started without them."
        case .settingsNotSaved: return "The settings couldn't be saved."
        case .configurationNotSaved: return "The configuration couldn't be saved or deleted."
        case .configurationUnreadable: return "The configuration couldn't be loaded, so nothing was changed."
        case .personalMixNotSaved: return "Personal Mix settings couldn't be saved."
        case .personalMixUnreadable: return "Saved Personal Mix settings couldn't be read, so defaults are in use."
        case .unexpected: return "Something unexpected went wrong."
        }
    }

    private var macHint: String {
        switch self {
        case .noUpdateSource, .badUpdateSource: return "Set one with “Update Source…” in the menu, or leave it empty to use the built-in source."
        case .updateSourceUnreachable: return "Check your internet connection and try again."
        case .updateServerError, .updateDownloadFailed: return "Try again in a few minutes. If it keeps happening, download the latest version from GitHub."
        case .updateInfoMalformed, .updateUnpackFailed, .updateMissingApp, .updateWrongApp, .updateDamagedApp: return "The published update is broken. Download the latest version from GitHub instead."
        case .updateStale: return "GitHub was still serving a cached copy. Wait five minutes and choose Check for Updates again."
        case .updateInstallerFailed, .updateSwapFailed: return "Make sure MixingSurface is in ~/Applications and that the folder isn't locked, then try again."
        case .noAddress: return "In the menu, choose SQ, SQ-Rack, CQ or Violet Audio dMix 128 under Format, then your mixer under Mixer. If it isn't listed, choose Enter Address… there and type the address on the mixer's network settings screen."
        case .mixerUnreachable: return "Check that the mixer is on and that this Mac is on the same network. Its address may have changed: open Mixer in the menu and choose it again. MixingSurface keeps trying."
        case .mixerSilent: return "Check that Format in the menu is right (SQ, SQ-Rack, CQ or Violet Audio dMix 128). On an SQ, the MIDI channel must match too (Utility → General → MIDI). MixingSurface keeps trying."
        case .badAddress: return "Enter it as four numbers with dots, such as 192.168.1.60, or choose the mixer under Mixer in the menu."
        case .localNetworkDenied: return "Turn MixingSurface on in System Settings → Privacy & Security → Local Network, then choose Reconnect."
        case .mixerBusy: return "Another app or device may be using the mixer's MIDI connection over the network; a CQ allows only one. Quit it, then choose Reconnect. Otherwise MixingSurface tries again every 15 seconds."
        case .namesNotRead: return "The faders still work. Close MixPad on any device that doesn't need it, then choose Reconnect, or type the names in Settings…."
        case .namesUnknownFormat: return "The faders still work. Type the names in Settings…, and turn off reading names there."
        case .mixerTaken: return "The faders still work. Quit CQ MixPad on any computer: a CQ takes only one app like it at a time. CQ MixPad on an iPad can stay open. MixingSurface tries again every 30 seconds, or turn off \"Use the CQ's names…\" in Settings…."
        case .offNetwork: return "Turn DHCP back on at the mixer, or give it a fixed address in this Mac's range with the same subnet mask, then choose it again under Mixer in the menu. With no router, give this Mac a fixed address in the mixer's range instead: System Settings → Network → the network it's on → Details → TCP/IP → Configure IPv4: Manually."
        case .searchFailed: return "Check that this Mac is on the mixer's network, and that MixingSurface is on in System Settings → Privacy & Security → Local Network. Or choose Enter Address… under Mixer in the menu."
        case .midiFailed: return "Quit and reopen MixingSurface. If it keeps happening, restart the Mac."
        case .extenderNotFound: return "Switch the Extender on, connect it by USB, and check it's in MC mode with the USB interface (hold SELECT on channel 1 while switching it on). If it has an unusual name, pick it under Extender Port in the menu."
        case .extenderSendFailed: return "Unplug the Extender's USB cable, plug it back in, and choose Reconnect."
        case .extenderBadAddress: return "In Settings…, under Extender, enter four numbers with dots, such as 192.168.1.70. The Extender shows its address on its displays while it waits for a connection."
        case .extenderNoAnswer: return "Check that the Extender is on, and that its address is the one in Settings…; it shows it on its displays while it waits. Hold SELECT on channel 1 while switching it on, and check it's set to MC, Network and SLAVE. If the Mac's own MIDI Network Setup is connected to it, disconnect it there. MixingSurface keeps trying."
        case .pageNotStarted: return "Raspberry Pi only. The faders still work. Another program is probably using the page's port: restart the Raspberry Pi. MixingSurface tries again every 30 seconds."
        case .changeRefused: return "Raspberry Pi only. The settings page was out of date, Show Lock is on, or another device changed the mixer at the same time. The page has been brought up to date, so try again."
        case .pageNoAnswer: return "Raspberry Pi only. The faders may still work. Check that this phone or computer is on the Raspberry Pi's network, and that the Raspberry Pi is on. The page keeps trying."
        case .pinRequired: return "Enter the PIN set by the engineer, or ask them to check or clear it in Personal Mix settings."
        case .layoutUnreadable: return "The old file was kept, with “unreadable” in its name, in ~/Library/Application Support/MixingSurface. Set the layout up again in Settings…, or send that file to whoever helps you."
        case .layoutNotSaved: return "Check that the disk isn't full and that ~/Library/Application Support is writable, then change something in Settings… to save again."
        case .settingsUnreadable: return "Raspberry Pi only. The old file was kept, with “unreadable” in its name, beside the new one. Choose the mixer again."
        case .settingsNotSaved: return "Raspberry Pi only. Check that the memory card isn't full or write-protected, then change the setting again."
        case .configurationNotSaved: return "What's set now is still in use. Check that the disk isn't full or write-protected, then try again."
        case .configurationUnreadable: return "The file may be damaged, not a MixingSurface configuration, or made by a newer version. Update MixingSurface and try again, or choose another one."
        case .personalMixNotSaved: return "Check that the disk or memory card isn't full or write-protected, then try again."
        case .personalMixUnreadable: return "The old file was kept, with “unreadable” in its name. Set up your Personal Mix options again."
        case .unexpected: return "Quit and reopen MixingSurface. If it keeps happening, copy the details and ask for help."
        }
    }
}

struct AppError: LocalizedError {
    let code: ErrorCode
    let details: String
    init(_ code: ErrorCode, _ details: String = "") { self.code = code; self.details = details }
    init(wrapping error: Error, as code: ErrorCode = .unexpected) {
        if let e = error as? AppError { self = e } else { self.init(code, error.localizedDescription) }
    }
    var errorDescription: String? { "\(code.summary) (\(code.rawValue))" }
}

enum ErrorReporter {
    static let listPage = "https://github.com/jonpikereally/MixingSurface/blob/main/ERRORS.md"
    static let listRaw = "https://raw.githubusercontent.com/jonpikereally/MixingSurface/main/ERRORS.md"
    static var hover: String { "Look this error code up on the MixingSurface error list: \(listPage)" }

    /// A plain diagnostic note in the same log (no user content).
    static func note(_ text: String) {
        write("\(ISO8601DateFormatter().string(from: Date())) NOTE \(text)\n")
    }

    static var logURL: URL { Platform.log }

    /// Where a line goes: the log file, unless the platform has something better.
    static var write: (String) -> Void = { line in
        let url = logURL
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func log(_ e: AppError) {
        write("\(ISO8601DateFormatter().string(from: Date())) \(e.code.rawValue) \(e.code.summary) \(e.details)\n")
    }

    static func details(_ e: AppError) -> String {
        """
        MixingSurface error \(e.code.rawValue): \(e.code.summary)
        Details: \(e.details.isEmpty ? "(none)" : e.details)
        What to try: \(e.code.hint)
        MixingSurface \(AppVersion.version) (built \(AppVersion.built)), \(Platform.system) \(ProcessInfo.processInfo.operatingSystemVersionString)
        Error list: \(listPage)
        Plain-text list for AI assistants: \(listRaw)
        """
    }
}
