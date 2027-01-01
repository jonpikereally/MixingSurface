# MixingSurface

## 1. What this is

A Behringer X-Touch Extender (USB, Mackie mode) controls an Allen & Heath SQ or CQ, or a Violet Audio dMix 128, one at a time (bought for an SQ-Rack, a CQ-18T and a dMix 128). **One project, two programs that share the mixer logic:** a Mac menu bar app (AppKit), and a program for a Raspberry Pi with no screen (section 11). Swift, `swiftc`, no packages. If it stops, the mix stays as it is and the mixer's own screen still works.

**Status 2026-12-18: v0.24, built and tested against pretend mixers. Its own-protocol messages have been tried one at a time on a real SQ-5 and CQ-18T (section 9). The app has connected to a real CQ-18T, and v0.14 has run with a real Extender and SQ-5, which showed that faders sprang back (section 7; fixed in v0.15, which works on the real Extender). v0.16 can reach the Extender over the network by itself (section 10); that part joined the real one, but the whole app hasn't run that way with a mixer. v0.17's Use SQ Layers has only met the pretend SQ. Nobody has worked through the rest of section 6. The Raspberry Pi program passes the same tests on a real Pi 4 (2026-12-16), and the same day was installed there and connected to a real SQ-Rack and Extender; the owner mixes with it there, also with four faders whose touch sensors are dead (v0.23). Not for a gig until section 6 passes.**

**v0.17 added:** the menu bar item is Configure (Configurations, Format, Mixer, Extender Port, Layer, Faders Control…), with Edit Layers… and Edit Faders Control… in their submenus; **Use SQ Layers** (section 9); messages on the displays keep whole words (`Controller.cells`); MS-211 when the mixer's address isn't on this computer's network (as after turning the mixer's DHCP off, seen on 2026-12-14).

**v0.20 added:** the menu bar item's menu has the settings in the main list as their own section (Settings…, Open Virtual Extender Surface Automatically, Show App In), not in a Settings submenu. The menu bar's own Settings menu is unchanged.

**Channel Pages** (v0.20, `Core/Pages.swift`): the pages of an open channel are chosen in Settings and on the Pi's page, for inputs and for auxes and LR, saved as `Layout.pages` by `PageSet` and only when they aren't the standard ones. A page is 7 `KnobItem` ids for knobs 2 to 8; `KnobItem.all` is every choice, and `Controller.pages` turns them into `KnobJob`s. Changing them leaves an open channel open. A new `MixerControl` needs a `KnobItem`; a test fails if one can't be reached. Menu items that open a submenu have no tooltip, because it covers the top of the submenu.

**v0.28 added (Mac and Raspberry Pi):**
- **Personal Mix for phones (`/mix`, Violet Audio dMix 128 only):** `Core/PersonalMix.swift`, `Core/PersonalMixPage.swift`, `Core/WebServer.swift` (moved from `Sources/Pi/`), `Mac/PersonalMixWindow.swift` (`⌘3`, standalone server on port `28080+`, off by default on Mac), and Pi Settings *Personal Mix (Phones)* section (on by default on Linux/Pi, offline SVG QR code). SQ4U-style Groups view (1–6 custom relative-drag group faders + pinned Master) and Channels view (In My Mix / group / All filters, stereo send pan, send mutes, Edit Groups). Server-side hard max-dB cap, strictly scoped to inputs/subgroups/FX returns, pure-Swift SHA-256 + constant-time compare + 5-try rate limit (`429`) for optional per-Aux PINs and Engineer PIN (`MS-404`, `MS-507`, `MS-508`), and Keep Screen Awake (`navigator.wakeLock` + silent Range/206 `/mix/awake.mp4`).
- **Make → Profile mixer selector:** `MixerMake` (`Allen & Heath` → `SQ`, `SQ-Rack`, `CQ`; `Violet Audio` → `dMix 128`) on Mac SettingsWindow, menu bar Format submenus, and Pi Settings web page.
- **iCON P1-M + D4T control surface option:** `SurfaceModel` (`xtouch_ext` / `icon_p1m`) in `Core/Surface.swift`, Mac SettingsWindow/menu bar, and Pi Settings (`--set surfaceModel=icon_p1m`). MCU device ID `0x14`, D4T RGB SysEx (`F0 00 02 4E 16 14 … F7`), 9th Master fader (`0xE8`/note `112`, Master LR or active sends bus), Bank ◄/► & Channel ◄/► navigation, 2-char assignment display, and USB Port 1 auto-selection (leaving Port 4 free for iMAP).

**v0.24 added: Live Monitor, Pause Mixer Link and Show Lock** (all in `Core`, both Mac and Pi):
- **Live Monitor** (`Core/Activity.swift`, `Mac/LiveMonitorWindow.swift`, Pi `/monitor` and `/monitor/all`): decodes MIDI NRPN, Extender MCU and native frames into plain words (`ParamLookup`), keeps separate Simple (300) and Advanced (400) ring buffers so periodic polling never evicts real control events, tracks `msg/s`, last activity and MIDI scene recall (`Controller.currentScene`), surfaces untouched fader moves (`without touch (ignored)`) in Simple view, and shows raw hex bytes on click. On Mac it opens with `⌘2`, follows Spaces and temporarily appears in the Dock/Cmd-Tab while open.
- **Pause Mixer Link** (`Bridge.mixerPaused`, session-only — never saved so a power cut always reconnects): closes both MIDI (51325) and native (51326) links without quitting, clears transient mixer errors and shows `<model> link paused` on the Extender. `Reconnect` or `Resume Mixer Link` unpauses it.
- **Show Lock** (`Bridge.showLocked`, saved on this computer/Pi, not in `Configuration`; `--set showLocked=on|off` on Pi): locks mixer, connection, layout, configuration load/delete and hardware REC 7+8 Steal SQ Layers during a show, while faders, mutes, sends, Reconnect, Resend, Resume Mixer Link and Live Monitor stay usable. On the Pi page, locked changes return `MS-402` ("Show Lock is on").

**v0.23 makes Require touch off work on a real Extender** by sending it Logic Control's touchless command (`MCU.touchless`, `0C 01`; `0C 00` when a touch is needed, on connect, on Resend Everything and on quitting). Without it, an Extender that has once been told where a fader belongs sends nothing at all for moves it feels no finger on, and pulls the fader back (measured on the real one with firmware 1.25, 2026-12-16; before it's told anything it does send them, which is why v0.22 looked right). With it on, all four bad faders sent their moves and stayed where they were put, the motors' own moves still weren't reported, and each fader sent its position once as it was turned on, which `motorUntil` ignores. Touch sensitivity (`0E ii ss`) did nothing for them. Both commands are in the Logic 7 manual, Appendix B.

**v0.22 added: Require touch to move faders** (`Bridge.needsTouch`, on by default, also on the Pi's page and as `--set needsTouch=off`). For an Extender whose touch sensors fail: off, a fader counts as touched while it moves, until it's been still for 0.15 s (`Controller.loose`; it was 0.4 s, but the Extender has to be told the new place soon). An unfelt move is still ignored for 2 s after the Extender connects, for 0.7 s after the app sends that motor somewhere else, and after that until the fader is still, so a hand on it during a layer change can't set the new channel's level (`motorUntil`). Moves of 100 or less (of 16383) don't start one. It also covers a lost network packet letting go of a fader in mid-move. It's this computer's setting, not a configuration's.

**v0.21 added:** with a channel open, the line under the name on display 1 is the page and how many there are (`Pg 2/3`, `Pg10/10`). It used to be the channel (`<Ip 1`). The open channel's SELECT blinks instead, on any mixer (it was only steady, and only if the mixer had taken the selection); while one is open, the sends bus's SELECT doesn't blink. An EQ band's knob gives its display the band's colour in MixPad (`MixerControl.bandColour`), except while that strip's fader is touched, because then it shows the fader's level. The other displays keep their channel's colour. An empty strip's display, normally off, is lit while its knob does something.

**Steal SQ Layers** (v0.20, `Core/Steal.swift`): copies the SQ's layers A–F into the app's own 8 and turns off Use SQ Layers. With Use SQ Layers on and REC's press picking layers, REC 7 and 8 together ask on the displays, SELECT 7 is YES and SELECT 8 is NO; any REC, 10 seconds or losing the mixer is no. Also in the Layer menu, in Settings and on the Pi's page (`steal`), each asking first. Gaps are closed and each SQ layer starts a new app layer; if that takes more than 8, repeated channels go in once, then the SQ's layers run on into each other in order and the end is left out, and the question says how many. A factory SQ has 75 channels besides LR and 8 layers of 7 hold 56, so its groups, FX sends, matrices and DCAs don't fit. Nothing is sent to the mixer. Not tried with a real Extender yet.

**v0.19 added:** a **Settings** menu: in the menu bar beside Configure when the app is in the Dock, and a submenu of the menu bar item (in place of its Settings… and Show App In). It holds All Settings…, **Open Virtual Extender Surface Automatically** (`Bridge.opensVirtualSurface`, this Mac's setting in `AppPresence.swift`, not in configurations; never chosen, it's on only for Dock Only, as the app did before) and Show App In. The checkbox is in the Settings window too.

**v0.18 added:** **Buttons and Knobs** in Settings and on the Pi's page: what pressing and holding SELECT, a knob and REC do (`Jobs.swift`, saved as `Layout.jobs`; only changes from the standard are kept). A new job, **spill**: one channel's sends to each strip's sends bus on the faders (`Controller.spilled`, `target`). With Use SQ Layers, the Layer menu lists A–F once and then the parts of the current one, named by the SQ's fader numbers ("faders 8-14"). The "SELECT button" column in Settings is now "Sends bus". **SELECT fixed:** the SQ selects by strip, on the layer it's showing, not by channel (seen on the SQ-Rack, 2026-12-14; PROTOCOL.md), so the app keeps track of that layer (`SQLayerGuess` in `Native.swift`) and sends the channel's strip there; off that layer it says so and puts back what was selected. The pretend SQ selects by strip too. **SQ-Rack under Format** (`MixerFormat`, saved as `sqRack`; the same SQ, address and layers): the rack has no faders, so SELECT moves its layer first (`Controller.sqIsRack`, `toShowLayer`, `NativeReader.showLayer`); an app's layer message was checked on the SQ-Rack with the owner's OK. The SQ-5 never gets one. Only tested with pretend mixers, apart from those checks.

## 2. Where it runs

| | |
|---|---|
| Production | Mac app, Apple silicon, macOS 13+, bundle `com.jonpike.mixingsurface` |
| Repo | github.com/jonpikereally/MixingSurface (public) |
| Source of truth | This folder |
| Settings | UserDefaults `readsNames` and `showsMeters` (both on by default), `mixer` (sq or cq), `mixerAddress`, `midiChannel`, `faderLaw`, `extenderPort`, `needsTouch`, `showLocked`, `appPresence` (`menuBar`, `dock` or `both`); the CQ's end in `-cq`. Layers in `~/Library/Application Support/MixingSurface/`: `layout.json` and `layout-cq.json`. Saved configurations in `Configurations/` there, one file each; `configuration` is the name of the one in use |
| Log | `~/Library/Logs/MixingSurface.log` |
| On a Raspberry Pi | 64-bit Linux, a systemd service; settings and log in section 11. The source is public since v0.14; there's no download to install |

## 3. Requirements

Xcode Command Line Tools and python3. Builds and tests run in Claude Code's sandbox, which has no MIDI ports, so anything with the real Extender needs a normal terminal.

## 4. Build, test, release

`./test.sh` (offline checks, then TCP against `Tests/fake_mixer.py` as an SQ in both tapers and as a CQ, then the mixers' own protocol against `Tests/fake_sq_native.py` and `Tests/fake_cq_native.py` (which fail the run if the app sends anything it shouldn't), then an Extender on the network against `Tests/fake_extender.py`, the network search against `Tests/fake_find.py`, then the whole bridge with each; needs ports 51325 and 51326 free; `--pi` uses 52361 for the settings page too).

**Never run `./build.sh`, `./release.sh` or `./test.sh` in this folder** (they refuse to). They'd replace `MixingSurface.app` here, and that may be the copy in use. Copy the project to `$TMPDIR` and build, test and release there, then copy back the source, `VERSION` and `updates/`, never the app. It's updated from GitHub, in the app.

`./test.sh --pi` runs all of that again on the Raspberry Pi's sockets and program, built for this Mac, then the Pi's own checks (`Tests/pi/`): MIDI hot-plug, settings, the settings page, saving and loading configurations, starting and stopping. `Tests/page.py` uses the running page as a browser would, then tries to misuse it. **Run both after changing anything in `Sources/Core`.** Two runs on one Mac take turns (`Tests/turn.py`); before that, they broke each other's results.

`./build.sh` makes `MixingSurface.app` beside it. `./build-pi.sh` makes the Raspberry Pi program (section 11); a Mac release doesn't need it.

Don't publish every small step (asked for on 2026-12-13): build and test in the copy, and release when asked or when there's a real update to install.

`./release.sh` writes `updates/`. The updater reads `updates/latest.json` from `main` in the public repo, so a push to `main` is a release. This folder has no `.git`: clone the repo somewhere temporary, copy the files across, commit and push from there.

Don't install builds on the owner's laptop. Push them; the app updates itself.

## 5. How it works

The code is in three folders, with no packages or modules between them. The Mac app is `Sources/Core` + `Sources/Mac`; the Raspberry Pi program is `Sources/Core` + `Sources/Pi`. `TCPStream`, `SurfaceMIDI` and `Platform` exist once in `Mac` and once in `Pi`, with the same names and the same functions: change both together. Nothing in `Core` may import AppKit, Network or CoreMIDI.

- **New work goes in `Core`** unless it's a window, a menu or the updater, so that both programs get it.
- A `Core` file that uses C calls such as `exit` or `setvbuf` needs the `#if canImport(Glibc)` lines from the top of `Probe.swift`. A Mac build doesn't notice when they're missing; only `./build-pi.sh` does.
- A new setting is read and written through `settings` in `Bridge`, not `UserDefaults`, and added to `FileSettings.change`, to the settings page (`SettingsPage` and `WebPage`), and to `Configuration` unless it belongs to the computer. Their explanations are shared, in `SettingsWords.swift`.
- **Saving never happens on the main thread.** Use `SafeFile.later`; a slow memory card would otherwise hold up the faders.
- A new error code whose hint mentions the Mac, a menu or Settings needs Pi words in `Pi/Platform.swift` (a test checks).

**Violet Audio dMix 128 support (added 2026-12-31, `Core/DMix.swift`):** VSKP over TCP port `1703` (faders with exact `app.js` curve, mutes, pans, aux/FX sends & aux send pans, spill, solo, names, colours `0..11` mapped to `0..7`, stereo link pairs `linkedLR`, show/scene tracking, and HPF/Gate/Comp/4-band EQ/GEQ channel pages), Socket.IO v4 WebSocket over port `80` for live VU meters and bidirectional `SELECT_CHANNEL` sync (without requesting `INIT`), mDNS `_nmos-node._tcp.local.` auto-discovery in `MixerFinder` (ephemeral UDP socket, `QU=1`, never binds `5353`), read-only `--dmix-probe <address>`, `layout-dmix.json`, and `Tests/fake_dmix.py`. Verified read-only against Firmware `3.0.6` on a real dMix 128 and against `Tests/fake_dmix.py` in `./test.sh` and `./test.sh --pi`. Not yet tested with a physical X-Touch Extender on the live dMix 128.

| File (in `Core` unless it says otherwise) | Job |
|---|---|
| `Params.swift` | SQ NRPN numbers. All 2,024 were compared with the PDF; none differed. |
| `Mixer.swift` | What each mixer family has, and every way the CQ and dMix differ. `Tests/cq_params.txt` holds all the CQ document's numbers, and the tests compare against it. |
| `DMix.swift` | Violet Audio dMix 128 support: exact `DMixFader` curve, `DMixMap` (collision-free `Param`s, VSKP keys, colours, `MixerControl` conversions), `DMixLink` (VSKP TCP 1703), `DMixMetersLink` (Socket.IO v4 / WebSocket port 80 VU meters & `SELECT_CHANNEL` sync), and read-only `DMixProbe` (`--dmix-probe`). |
| `Levels.swift` | dB tables, linear/audio taper, taper detection, pan |
| `MIDIParser.swift` | Byte stream to messages; NRPN read and write |
| `Surface.swift` | Mackie messages; `SurfacePainter` sends only changes |
| `Controller.swift` | All the logic, with no I/O, so tests can drive it |
| `Activity.swift` | Live Monitor event ring buffers (Simple/Advanced), message rate and reverse NRPN/MCU decoding (`ActivityLog`, `ParamLookup`) |
| `Jobs.swift` | What SELECT, the knobs and REC can do (`StripJob`), each press and hold (`Gesture`), and the standard for each mixer. `Controller.pressed` waits for a button to be let go only when holding it does something too. |
| `Pages.swift` | What's on an open channel's pages: the standard ones, what a knob can do (`KnobItem`) and what the displays call it |
| `Steal.swift` | Steal SQ Layers: how the SQ's layers are dealt onto the app's 8 (`StolenLayers`), and its words. Asking on the Extender is in `Controller` |
| `Finder.swift` | Finds mixers on the network by name (`MixerFinder`), and says when an address is on none of this computer's networks (MS-211). The Mixer menu that lists them is `Mac/MixerPicker.swift` |
| `Link.swift` | TCP to the mixer, port 51325, reconnecting |
| `Native.swift` | The mixers' own protocol, TCP 51326 (section 9): connecting, snapshots, meters. `NativeRequest` is the full list of what it can send. |
| `MixerControl.swift` | Every EQ, gate, compressor, high-pass and graphic EQ setting: its range, its words, and where each mixer keeps it |
| `ControlTest.swift`, `SoloTest.swift`, `SelectTest.swift` | `--sq-select-test` (selects an input, as its Sel key would), `--sq-control-test`, `--cq-control-test`, `--sq-solo-test`, `--cq-solo-test`: move one setting or solo on a real mixer and put it back |
| `Watch.swift`, `tools/cq_watch.py` | `--sq-watch` and the CQ listener: print what a mixer announces while someone moves things in MixPad |
| `Probe.swift` | `--sq-probe`, `--cq-probe`: checks that protocol on a real mixer, reading only, and saves what it sent |
| `Commands.swift` | The `--` commands that both programs take |
| `Configuration.swift` | Everything that's set, for both kinds of mixer, as one file; the folder of saved ones (`Configurations`). Supports partial loading via `ConfigurationPart` (Mac **Load Parts** submenu and Pi **Load parts…** dialog) and mobile export (`Content-Disposition: attachment` on Pi `/configurations/<name>`, plus Web Share when supported). Loading first keeps an unsaved setup as “Before last load”. `Bridge.use` puts one into effect, and leaves the connection alone if the mixer is the same. The menu is `Mac/ConfigurationsMenu.swift` |
| `Net.swift`, `SafeFile.swift`, `Shared.swift` | Socket calls that differ between macOS and Linux; saving that survives a power cut; small shared things |
| `Mac/` and `Pi/TCPStream.swift` | One TCP connection: Apple's Network framework, or plain sockets |
| `NetworkExtender.swift` | The Extender over Ethernet: RTP-MIDI in plain UDP, for both programs. Invites the Extender, checks on it every 1.5 s, gives up after 5 s of silence and invites it again (section 10) |
| `Mac/` and `Pi/SurfaceMIDI.swift` | The Extender's port: CoreMIDI, or the kernel's `/dev/snd/midiC*D*` files |
| `Mac/VirtualSurfaceWindow.swift` | On-screen X-Touch Extender window (drives the same `Controller` events and `StripView` / meters as the hardware) |
| `Mac/LiveMonitorWindow.swift` | Live Monitor window (`⌘2`): two-dot status bar, Simple/Advanced stream, source/direction/search filters, pause, copy and raw bytes inspector |
| `Pi/WebServer.swift`, `Pi/SettingsPage.swift`, `Pi/WebPage.swift` | The settings page (section 11): a small web server on its own queue; what the page shows and may change; the page itself |
| `Bridge.swift` | Joins them; error reporting |

Protocol sources:

- SQ: "SQ MIDI Protocol" Issue 5 (firmware 1.5.0+), https://www.allen-heath.com/content/uploads/2023/11/SQ-MIDI-Protocol-Issue5.pdf
- CQ: "CQ MIDI Protocol" firmware V1.2 Issue 4, read from a dealer's copy: https://www.rentex.com/wp-content/uploads/2025/03/CQ_MIDI_Protocol_V1_2_0_iss4.pdf

- Visible strips are read again every 2 s, which also catches scene recalls and dead connections.
- A level just sent is held for 0.35 s so older answers can't fight the finger, then read back.
- Automatic taper assumes audio until a linear value shows up. Audio numbers are lower for the same dB, so a wrong guess can only come out quieter. On a CQ automatic always means audio, the only table in its document. Keep it that way.

## 6. First test with the real gear

PA and headphones **off or down**. In order:

1. `MixingSurface.app/Contents/MacOS/MixingSurface --ports` finds the Extender; `--monitor` shows `touch`, `fader`, `mute`… when you use it. `(not used)` on a fader touch means the Mackie note numbers are wrong for this firmware.
2. Connect the mixer (do all of this once per mixer). Faders should go to the mixer's levels and nothing on the mixer should change.
3. Move one fader to 0 dB, then -20. The mixer should agree at 0. On the CQ check -20 and +5 too: its document only prints audio taper but mentions a fader law setting. If the numbers are off, look for that setting. The SQ PDF's -20 example and its table differ by about 0.6 dB, so note which the mixer matches.
4. Move a fader on the mixer (screen or MixPad); the motor follows.
5. Mute, pan, REC layers, SELECT (press selects on an SQ, hold does sends), then recall a scene.
6. Use the MC6 PRO at the same time. The CQ document says only one network MIDI connection is possible; the SQ may be the same (MS-206).
7. Pull the network cable for 10 s, then the Extender's USB. Both should come back with no level changes.

## 7. Not confirmed

- Extender in MC mode: the 72 (hex) colour message, the knobs and the SOLO buttons. From general Mackie/X-Touch knowledge, not a Behringer document. **Confirmed on a real Extender (firmware 1.22, 2026-12-14, `--monitor`):** the port is `X-Touch-Ext X-TOUCH_INT` and is found by itself, also after it was away; device ID 15 (hex); touch notes 104–111 (strips 1, 2, 7, 8 tried); REC, MUTE and SELECT notes; faders send 0 to 16380. It doesn't report moves its own motors make (all 8 driven up and down over the network, 2026-12-15: none came back). Touch sensing can fail on single faders: then they send moves with no touch note, the app ignores them, and they spring back. After starting it repeats `F0 00 00 66 15 01 …` (Mackie's "who are you") and `… 14 V1.22` a few times. The app doesn't answer and nothing seems to need it.
- **The Extender drives a fader back to the last position it was *told*, a moment after the finger lifts.** A move by hand doesn't count until it's sent back. v0.14 only told it about moves that came from the mixer, so faders returned to old places, and the next touch sent that level (seen on 2026-12-14: off, then 0 dB). `SurfacePainter.told` and the test "the Extender drives a fader back" cover it. v0.15 was tried on the real Extender the same day and works.
- An SQ seems to take one network MIDI connection at a time, like a CQ: while the app was connected to an SQ-5, a second connection to port 51325 was reset each time (MS-206). So quit the app before `--sq-probe`, or it can't compare with MIDI.
- The CQ document says it announces changes made on the unit or in its app. Whether the SQ does too, and whether either echoes what it's sent. The app copes either way.
- Whether CQ firmware after 1.2 changed anything from Issue 4. No later document turned up.
- Whether SQ firmware 1.6 changed anything from Issue 5. Allen & Heath's 1.6 article couldn't be read (HTTP 403).

## 8. Do not

- Send a level on connect, on a layer change or from an untouched fader (unless Require touch to move faders is off, and then only as `Controller.moved` allows).
- Turn SOLO → SoftKeys on by default; a SoftKey can recall a scene.
- Let the CQ switch to linear taper by itself. 0 dB in linear numbers is about +6 on audio taper.
- Show an alert inside a `DispatchQueue.main` block; it freezes the faders. Use `outsideMainQueue`.
- Draw text with `(str as NSString).draw(in:withAttributes:)` inside `NSView.draw(_:)` (especially with `NSFont.monospacedSystemFont`); on macOS 26 it can throw `NSInvalidArgumentException` inside CoreText `TAttributes::ApplyFont`. Use `NSTextField(labelWithString:)` subviews instead.
- Add a message that changes something to `NativeRequest`, until that control has been checked on a real mixer. So far that's solo and everything in `MixerControl` on an input, an aux or LR of an SQ-5, and solo plus every implemented CQ setting on an input, LR and Out 1 of a CQ-18T (section 9). Don't publish a new one before its check.
- Reuse or renumber an `MS-` code. New ones go in `Errors.swift` and `ERRORS.md`.
- Make a `Bridge` in a test or helper program without `MS_FOLDER` set. A Bridge loads and saves the layout in `Platform.data`, which is the real app's folder otherwise: on 2026-12-14 a Settings-drawing helper saved "Use SQ Layers" into the user's own `layout.json`, and the next test run read it and failed. `test.sh` and `Tests/main.swift` set it now.

## 9. Full control, like MixPad or Mixing Station (started: names, colours, meters, solo, EQ/gate/comp switches)

The documented MIDI protocol stops at levels, mutes, pans, sends, scenes and SoftKeys. The rest needs the private protocol MixPad uses (TCP 51326 plus UDP). **Everything learned about it is in `PROTOCOL.md`: read that before touching `Native.swift`, `MixerControl.swift`, `Watch.swift` or `tools/cq_watch.py`**, and add new findings there, not here.

- **SQ:** all 26 input settings in `MixerControl` have been checked on a real SQ-5. Auxes and LR can be opened too, with the graphic EQ and the LF and HF width and shape: checked on the SQ-5 on 2026-12-13. Aux compressors are shown but locked.
- **Use SQ Layers (v0.17):** `Layout.followsMixer`, saved with the layout. `MixerSnapshot.layers` reads the SQ's layers A-F from the snapshot and `MixerSnapshot.layerKey` its layer keys (`PROTOCOL.md`). `Controller` cuts each layer into parts of 7 or 8 (`parts`, `layers`, `layerTitle`); everything that lists or picks layers uses `controller.layers`, not `layout.layers`. REC 1-6 are A-F, REC 7 and 8 back and on along a layer. Only listening: the app never changes the SQ's own layer, and that would need asking first. Checked with the pretend SQ (`--layer-key`), not on the real one.
- **Spill (after v0.17):** a job for SELECT, a knob or REC (Buttons and Knobs). While `Controller.spilled` is set, strip n's target is the channel's send to strip n's sends bus, with the bus master as its channel, so names, meters, SOLO and MUTE's light are the bus's. MUTE is refused then, on purpose: a press meant for a channel mustn't cut a whole monitor mix. It moves the same send levels and send pans as the bus view, nothing new on the mixer. Picking a layer, a bus or Main Mix ends it.
- **SQ selecting (v0.13):** a short press on SELECT selects the strip's channel on the mixer and a hold (0.5 s) does sends on faders. The SQ's Sel message only counts by strip of the layer it's showing (after v0.17: `SQLayerGuess`); an SQ-Rack's layer is moved to reach a channel (Format: SQ-Rack, the owner's choice); never send an SQ with faders a layer change without asking the owner. The light follows the mixer's own word, and the bus with its sends on the faders blinks. Opening a channel selects it, and SELECT moves an open channel's knobs along. The mixer's own Sel keys only move the light. On a CQ SELECT still does sends on a press: nobody has seen a CQ share its selection.
- **CQ:** the app shows names, all 6 colours (orange mapped to yellow), meters (inputs, ST, USB, Bluetooth, outputs 1-6, FX returns 1-4 and LR), live solo (Listen) via UDP `0A` + toggle, and opens inputs 1-16, outputs and LR on the knobs, while it keeps the one place the CQ has for a computer. On a real CQ-18T on 2026-12-13, reading and writing were checked for all `MixerControl` settings (`--cq-probe`, `--cq-control-test` on input 8, LR, and Out 1), solo (`--cq-solo-test` on input 8, verified visually and via UDP `0A`), all colours, and meters (input 1, ST, Bluetooth, Out 1-6, FX 1-4, LR). CQ-18T has no graphic EQ. Output compressors are locked like an SQ's auxes.
- The SQ and CQ share `MixerSnapshot`, `MixerControl`, `NativeReader` and the test tools; what differs is in `NativeMap`, `place(_:)`, `NativeHandshake` and `MixerControl.onCQ`. `Tests/fake_cq_native.py` is the pretend CQ.
- Never move an aux compressor without asking: on the SQ-5 used for testing they're in-ear limiters.
- Captures hold channel names and the mixer's user profiles: never commit, share or quote one.

Next: one control at a time, checked against MixPad: what isn't known on the CQ yet, then preamp gain last. Add each to `MixerControl` and try it with `--sq-control-test` or `--cq-control-test`. Ask before trying any of them on a real mixer. Keep MIDI for the faders until the private link has proved itself. Ask before anything that switches 48V or jumps preamp gain.

## 10. Without a laptop

The goal is the Extender on an iPad, or straight on the network. **Decided 2026-12-13:** when the Extender arrives, build the iPad app and test the Ethernet connection. The Raspberry Pi program (section 11) doesn't have to wait for it.

When it arrives: first section 6 over USB on the Mac, then the same over Ethernet (RTP-MIDI in Audio MIDI Setup), then the iPad app.

- **iPad:** checked against the iOS 27.2 SDK. Everything that talks to the mixer and the Extender (`Bridge`, `Controller`, `Link`, `Native`, `SurfaceMIDI` and the rest) compiles unchanged. The files in `Sources/Mac` other than `SurfaceMIDI`, `TCPStream` and `Platform` are Mac-only and need iPad versions. Not tried on a real iPad.
- Behringer calls the Extender class-compliant over USB, for macOS and Windows; nothing found that confirms iPadOS.
- iPadOS pauses apps that aren't on screen, so plan for running side by side with MixPad.
- Installing from Xcode with a free Apple account lasts 7 days; a paid developer account (US$99 a year) makes it a year. The self-updater can't work on an iPad.
- **Network:** the Extender's Ethernet port carries RTP-MIDI, meant for DAWs. The SQ and CQ don't understand it, so something still has to translate. Users report it working with Logic, but with sessions that need reconnecting after sleep. USB works (v0.15), and **so does the network, on a Mac, since 2026-12-14** (v0.15, no change to the app). How it was set up:
  - Extender: hold SELECT 1 while switching on; encoder 2 to Network, encoder 3 to "Mode", encoder 4 from MASTER to SLAVE (MASTER comes first in the manual's diagram, with 192.168.1.101 as the address it calls; display 5 says "SlvPort" in MASTER and "Port" in SLAVE), encoder 3 to "DHCP", encoder 4 to ON, SELECT 1 to save. Slave: the Mac connects to the Extender's address, port 5004.
  - Mac: Audio MIDI Setup > MIDI Studio > Configure Network Driver, a new session of type RTP (not Network MIDI 2.0). With "X-Touch" in its name, `SurfaceMIDI.pick` should find the port without Settings; a USB port named X-Touch-Ext wins over it.
  - The Extender shows "IP: ... wait..." until a session is connected; the message goes away when it is. So that screen means it's on the network but nothing has joined.
  - What went wrong first: The Extender answered ping, but no invitation on UDP 5000 to 5011 (the same test did get an answer from the Mac's own session), and it didn't call the Mac on 5004 or 5005 in 25 seconds. macOS said "didn't respond to the connection request". The Extender's role hadn't been changed, so it was most likely still MASTER, which calls out and answers nobody. **Switched to SLAVE, it accepted an invitation at once** (it calls itself "X-TOUCH-"). The Mac's session then connected: the Extender is listed as a peer and its "wait..." message went away. Once Extender Port was set to that session, it worked. The app doesn't follow when the Extender joins a different session from the one chosen under Extender Port. The Mac's session was on port 5006, had no peers, and had "Who may connect to me" on No one, which matters only in MASTER role.
  - `defaults -currentHost read com.apple.MIDI` shows the session's `port`, `join-policy` (0 = No one) and `peers`.
  - The session's port exists whether or not the Extender is there, so the app can't see it leave or come back, and won't redraw by itself (worked out from the code; switching the Extender off and on, and the Mac sleeping, haven't been tried. macOS saved the Extender under `persistent-peers`, so it may rejoin by itself). "Resend Everything to the Extender" does. If that's a nuisance, redraw when its `F0 00 00 66 15 01` greeting arrives.

- **The app connects to the Extender by itself** (v0.16): Settings > Extender > Location > Network, or Extender Port in the menu. It needs no session in macOS. Asked for because after unplugging the Extender it had to be connected again by hand in MIDI Network Setup every time.
  - Why not through macOS: `MIDINetworkSession.default()` comes back empty on macOS 26.6 (disabled, port 0) even with sessions running, and the property that holds them (`apple.midirtp.session`) isn't documented.
  - `extenderOnNetwork` and `extenderAddress` are the settings. A MIDI port that's plugged in stays open but is ignored while the first is on.
  - It sends no recovery journal and skips the one that arrives. When a packet goes missing it lets go of everything that was held, so a fader can't stay "touched".
  - The goodbye goes to another port than the MIDI and can overtake it, so quitting waits about 60 ms between clearing the displays and saying goodbye.
  - **Tried on the real Extender on 2026-12-14** with this class alone, not the whole app: it joined in 0.01 s, the displays showed what was sent (several messages in a packet, no journal), and faders, touch, knobs, knob presses and one each of REC, SOLO, MUTE and SELECT all arrived. Switched off and on again, it was noticed after about 5 s and joined again 11 s later by itself. Not tried: a whole session with the mixer, the motors, the Mac sleeping, and macOS's own session connected at the same time (it was disconnected first).
  - The Raspberry Pi program can do it too, but its settings page and `--set` don't offer it yet.

## 11. Raspberry Pi (started 2026-12-13, first run on a Pi 4 on 2026-12-16)

The same mixer logic without a computer: a Raspberry Pi beside the Extender, started by systemd.

- **Works in tests on a Pi 4 (1 GB, Raspberry Pi OS Lite 64-bit, Debian 13) and on a Mac:** connecting, names, meters, solo, settings, the settings page, configurations, MIDI hot-plug, saving, stopping cleanly. Idle with a pretend mixer it used 16 MB and under 1% of one core. **Installed on 2026-12-16 with `pi/install.sh`, and connected to a real SQ-Rack (found with Find mixers) and the Extender by USB, at 18 MB and about 3% of one core; the owner says the faders work.** Since 2026-12-17 it runs on Wi-Fi with the system write-protected, and has come back from 3 real power cuts with its settings and no card errors.
- **Build for the Pi:** `./build-pi.sh` writes `build/mixingsurface`, one file with nothing to install beside it (about 68 MB). It needs swift.org's own toolchain and the Static Linux SDK of exactly the same version (6.4.3 worked); Xcode's Swift can't do it. Neither has to be installed, only unpacked. It also needs mimalloc's source, the version in the SDK (2.2.4), because **the SDK's own mimalloc is built for ARMv8.1 and a Pi 4 (Cortex-A72, ARMv8.0) stops at its first instruction ("Illegal instruction", exit 132)**; the build replaces it, then checks every instruction against a Cortex-A72 and refuses to finish if one is too new. It calls `swiftc` directly because SwiftPM can't write its caches in Claude Code's sandbox.
- **Test on the Pi itself: `./build-pi.sh --tests`** makes `build/pi-suite`; copy it there and run `bash run.sh` (about 9 minutes, all of `test.sh`), or `bash try.sh` for a one-minute check with a pretend SQ. Do it after changing `Sources/Core` or `Sources/Pi`: the Mac's Foundation isn't the Linux one. Tests of Mac-only parts are inside `#if os(macOS)`.
- **Trap: `Timer(timeInterval:repeats:)` goes off at once on Linux**, then keeps time. `NativeReader`'s 10-second limit ended every connection as it opened (MS-207), and no test on a Mac could see it. Use `Timer(fire:interval:repeats:)`; `test.sh` refuses the other one in `Core` and `Pi`.
- **Trap:** `pkgutil --check-signature` says "invalid signature" about everything inside Claude Code's sandbox. Check the toolchain in a normal terminal.
- **Settings:** `config.json` in `/var/lib/mixingsurface` (or `$MS_FOLDER`), with the Mac's names for things. `mixingsurface --set mixer=sq mixerAddress=192.168.1.60 midiChannel=1` (and `sqRack=on` for an SQ-Rack), then restart the service. Layers are beside it in the Mac's format, so the Mac's `layout.json` can be copied across.
- **Errors** go to the journal. `Platform.useOwnWords()` replaces hints that talk about a Mac; a new code that can happen on the Pi needs words there too.
- **Settings page:** `http://mixingsurface.local` once the Pi has that name; port 80, or 8080 when the system won't allow 80 (`MS_WEB=address:port` overrides it). It shows what's connected and every problem with its code, and has everything the Mac's Settings window has, plus saved configurations, the Extender port, Reconnect, Resend and the log. It can't change anything on the mixer. Configurations download and upload as the same files the Mac uses.
  - **The systemd unit needs** `AmbientCapabilities=CAP_NET_BIND_SERVICE` for port 80 without running as root.
  - **No password:** anyone on that network can already reach the mixer's own ports. It does refuse other websites: the Host must be a local name or an address, a change must be JSON from its own page, and nothing is loaded from outside.
  - It has its own queue and limits (24 connections, 64 KB, 10 s each), so nothing sent to it can hold up the faders. All pages together cost the main thread at most five looks a second, plus one for each change.
  - `Pi/WebPage.swift` holds ordinary HTML, CSS and JavaScript in raw strings. Copy the JavaScript out and run `node --check` on it after editing, because Swift won't notice a mistake in it.
- **Install on a Pi** (`pi/`, written 2026-12-16): copy `pi/mixingsurface.service`, `pi/install.sh` and `build/mixingsurface` into one folder on it, then `sudo bash install.sh`. It tries the new program before replacing the old one, makes a `mixingsurface` user in the `audio` group, turns off Wi-Fi power saving and starts the service. Run it again to update; `--remove` takes it off. Settings are never touched. Change settings by hand with `sudo -u mixingsurface mixingsurface --set …`, or the saved file belongs to the wrong user.
- **Safe to unplug (`pi/readonly.sh prepare|on|off|status`):** Raspberry Pi OS's own overlay (`overlayroot=tmpfs` at the start of `cmdline.txt`). The card is mounted read-only at `/media/root-ro` and every change lives in memory. `pi/mixingsurface-keep`, started by a systemd path unit, unlocks the card for a moment to copy changed settings through. `bash Tests/keep.sh` on a Pi checks it.
  - Traps: the 949 MB swap file would be copied into memory, so `prepare` leaves only zram. Locking the card again can fail with EBUSY while a replaced file is still in use, so it's retried. `on` stops the apt and similar timers, which would fill memory. `systemd-remount-fs` shows as failed, which is harmless.
  - A file copied to the Pi lasts until it restarts, but `install.sh` puts the program on the card. A settings copy that fails only shows in the journal, not on the page yet.
- **Power cuts and the mixer (v0.23):** an SQ takes one MIDI connection. After a power cut it isn't told, keeps the dead one and resets every new one (MS-206), for 1.5 to 3 minutes on a real SQ-Rack. So on the Pi both links always call from the same port (`MixerLink.ownPort`, `NativeReader.ownPort`): the new call doesn't fit the old connection, which makes the mixer's system drop it. Closing them resets instead of saying goodbye, because a goodbye can hold the port for a minute. **`bash Tests/powercut.sh [program]` on a Pi** checks it with pretend network and power cuts; v0.23 without this failed all of them. It can't work if the Pi comes back with another address.
- **Next:** say on the page when settings can't be copied to the card, find the mixer again by name when its address has changed, restart and shut down buttons.
