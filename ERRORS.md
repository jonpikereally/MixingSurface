# MixingSurface error codes

**Getting help from an AI assistant:** in MixingSurface, click the ⚠️ Problem row (or the error alert), press **Copy Error Details**, and paste that into the assistant together with a link to this page. On a Raspberry Pi, the same button is under the problem on the settings page.

Every error the app, its installer or its updater shows has a code. Codes are never reused.

| Code | What happened | What to try |
|---|---|---|
| MS-101 | No update source is set. | Set one with “Update Source…” in the menu, or leave it empty to use the built-in source. |
| MS-102 | The update source isn't a web link or a file path. | Set one with “Update Source…” in the menu, or leave it empty to use the built-in source. |
| MS-103 | Couldn't reach the update source. | Check your internet connection and try again. |
| MS-104 | The update server returned an error. | Try again in a few minutes. If it keeps happening, download the latest version from GitHub. |
| MS-105 | The update information is damaged or in the wrong format. | The published update is broken. Download the latest version from GitHub instead. |
| MS-106 | Couldn't download the update. | Try again in a few minutes. If it keeps happening, download the latest version from GitHub. |
| MS-107 | Couldn't unpack the downloaded update. | The published update is broken. Download the latest version from GitHub instead. |
| MS-108 | The downloaded update doesn't contain MixingSurface. | The published update is broken. Download the latest version from GitHub instead. |
| MS-109 | The downloaded update is a different app. | The published update is broken. Download the latest version from GitHub instead. |
| MS-110 | The downloaded update is damaged. | The published update is broken. Download the latest version from GitHub instead. |
| MS-111 | Couldn't start installing the update. | Make sure MixingSurface is in ~/Applications and that the folder isn't locked, then try again. |
| MS-112 | Installing the update failed, so the previous version was kept. | Make sure MixingSurface is in ~/Applications and that the folder isn't locked, then try again. |
| MS-113 | The download was an older version than the update announced, so nothing was installed. | GitHub was still serving a cached copy. Wait five minutes and choose Check for Updates again. |
| MS-201 | No mixer address is set yet. | In the menu, choose SQ, SQ-Rack, CQ or Violet Audio dMix 128 under Format, then your mixer under Mixer. If it isn't listed, choose Enter Address… there and type the address on the mixer's network settings screen. |
| MS-202 | Can't connect to the mixer. | Check that the mixer is on and that this Mac is on the same network. Its address may have changed: open Mixer in the menu and choose it again. MixingSurface keeps trying. |
| MS-203 | The mixer is connected but isn't answering. | Check that Format in the menu is right (SQ, SQ-Rack, CQ or Violet Audio dMix 128). On an SQ, the MIDI channel must match too (Utility → General → MIDI). MixingSurface keeps trying. |
| MS-204 | The mixer address isn't a valid IP address. | Enter it as four numbers with dots, such as 192.168.1.60, or choose the mixer under Mixer in the menu. |
| MS-205 | macOS is blocking MixingSurface from the local network. | Turn MixingSurface on in System Settings → Privacy & Security → Local Network, then choose Reconnect. |
| MS-206 | The mixer keeps closing the connection. | Another app or device may be using the mixer's MIDI connection over the network; a CQ allows only one. Quit it, then choose Reconnect. Otherwise MixingSurface tries again every 15 seconds. |
| MS-207 | Couldn't read the channel names or settings from the mixer. | The faders still work. Close MixPad on any device that doesn't need it, then choose Reconnect, or type the names in Settings…. |
| MS-208 | This mixer's firmware isn't one MixingSurface can read names and settings from. | The faders still work. Type the names in Settings…, and turn off reading names there. |
| MS-209 | Another app has the CQ, so its names and settings can't be read. | The faders still work. Quit CQ MixPad on any computer: a CQ takes only one app like it at a time. CQ MixPad on an iPad can stay open. MixingSurface tries again every 30 seconds, or turn off "Use the CQ's names…" in Settings…. |
| MS-210 | Couldn't search the network for mixers. | Check that this Mac is on the mixer's network, and that MixingSurface is on in System Settings → Privacy & Security → Local Network. Or choose Enter Address… under Mixer in the menu. |
| MS-211 | The mixer's address isn't on this Mac's network. | Turn DHCP back on at the mixer, or give it a fixed address in this Mac's range with the same subnet mask, then choose it again under Mixer in the menu. With no router, give this Mac a fixed address in the mixer's range instead: System Settings → Network → the network it's on → Details → TCP/IP → Configure IPv4: Manually. |
| MS-301 | Couldn't start CoreMIDI. | Quit and reopen MixingSurface. If it keeps happening, restart the Mac. |
| MS-302 | The X-Touch Extender isn't connected to this Mac. | Switch the Extender on, connect it by USB, and check it's in MC mode with the USB interface (hold SELECT on channel 1 while switching it on). If it has an unusual name, pick it under Extender Port in the menu. |
| MS-303 | Sending a message to the X-Touch Extender failed. | Unplug the Extender's USB cable, plug it back in, and choose Reconnect. |
| MS-304 | The X-Touch Extender's network address is missing or isn't valid. | In Settings…, under Extender, enter four numbers with dots, such as 192.168.1.70. The Extender shows its address on its displays while it waits for a connection. |
| MS-305 | The X-Touch Extender doesn't answer over the network. | Check that the Extender is on, and that its address is the one in Settings…; it shows it on its displays while it waits. Hold SELECT on channel 1 while switching it on, and check it's set to MC, Network and SLAVE. If the Mac's own MIDI Network Setup is connected to it, disconnect it there. MixingSurface keeps trying. |
| MS-401 | The settings page couldn't start. | Raspberry Pi only. The faders still work. Another program is probably using the page's port: restart the Raspberry Pi. MixingSurface tries again every 30 seconds. |
| MS-402 | That change wasn't made. | Raspberry Pi only. The settings page was out of date, Show Lock is on, or another device changed the mixer at the same time. The page has been brought up to date, so try again. |
| MS-403 | The settings page can't reach the Raspberry Pi. | Raspberry Pi only. The faders may still work. Check that this phone or computer is on the Raspberry Pi's network, and that the Raspberry Pi is on. The page keeps trying. |
| MS-404 | A PIN is required, or the PIN wasn't right. | Enter the PIN set by the engineer, or ask them to check or clear it in Personal Mix settings. |
| MS-501 | The saved layout couldn't be read, so the standard layout is in use. | The old file was kept, with “unreadable” in its name, in ~/Library/Application Support/MixingSurface. Set the layout up again in Settings…, or send that file to whoever helps you. |
| MS-502 | The layout couldn't be saved. | Check that the disk isn't full and that ~/Library/Application Support is writable, then change something in Settings… to save again. |
| MS-503 | The saved settings couldn't be read, so MixingSurface started without them. | Raspberry Pi only. The old file was kept, with “unreadable” in its name, beside the new one. Choose the mixer again. |
| MS-504 | The settings couldn't be saved. | Raspberry Pi only. Check that the memory card isn't full or write-protected, then change the setting again. |
| MS-505 | The configuration couldn't be saved or deleted. | What's set now is still in use. Check that the disk isn't full or write-protected, then try again. |
| MS-506 | The configuration couldn't be loaded, so nothing was changed. | The file may be damaged, not a MixingSurface configuration, or made by a newer version. Update MixingSurface and try again, or choose another one. |
| MS-507 | Personal Mix settings couldn't be saved. | Check that the disk or memory card isn't full or write-protected, then try again. |
| MS-508 | Saved Personal Mix settings couldn't be read, so defaults are in use. | The old file was kept, with “unreadable” in its name. Set up your Personal Mix options again. |
| MS-999 | Something unexpected went wrong. | Quit and reopen MixingSurface. If it keeps happening, copy the details and ask for help. |
| MS-601 | The installer couldn't copy the app into ~/Applications. | Check ~/Applications exists and isn't locked, then run the installer again. |
| MS-602 | The installer couldn't sign the app for this Mac. | Run the installer again; if it repeats, run `xattr -cr ~/Applications/MixingSurface.app` first. |
| MS-603 | The app was installed but couldn't be opened. | Open it from ~/Applications yourself. |
