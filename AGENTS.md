# MixingSurface

## 1. What this is

Menu bar app: Behringer X-Touch Extender (USB, Mackie mode) controls an Allen & Heath SQ or CQ, one at a time (bought for an SQ-Rack and a CQ-18T). Swift + AppKit, `swiftc`, no packages. If it stops, the mix stays as it is and the mixer's own screen still works.

**Status 2026-12-13: v0.13, built and tested against pretend mixers. Its own-protocol messages have been tried one at a time on a real SQ-5 and CQ-18T (section 9), and the app has connected to a real CQ-18T, but nobody has worked through section 6, and there's no Extender yet (on order). Not for a gig until section 6 passes.**

## 2. Where it runs

| | |
|---|---|
| Production | Mac app, Apple silicon, macOS 13+, bundle `com.jonpike.mixingsurface` |
| Repo | github.com/jonpikereally/MixingSurface (public) |
| Source of truth | This folder |
| Settings | UserDefaults `readsNames` and `showsMeters` (both on by default), `mixer` (sq or cq), `mixerAddress`, `midiChannel`, `faderLaw`, `extenderPort`, `appPresence` (`menuBar`, `dock` or `both`); the CQ's end in `-cq`. Layers in `~/Library/Application Support/MixingSurface/`: `layout.json` and `layout-cq.json` |
| Log | `~/Library/Logs/MixingSurface.log` |

## 3. Requirements

Xcode Command Line Tools and python3. Builds and tests run in Claude Code's sandbox, which has no MIDI ports, so anything with the real Extender needs a normal terminal.

## 4. Build, test, release

`./test.sh` (offline checks, then TCP against `Tests/fake_mixer.py` as an SQ in both tapers and as a CQ, then the mixers' own protocol against `Tests/fake_sq_native.py` and `Tests/fake_cq_native.py` (which fail the run if the app sends anything it shouldn't), then the network search against `Tests/fake_find.py`, then the whole bridge with each; needs ports 51325 and 51326 free).

**Never run `./build.sh` or `./release.sh` in this folder.** Both replace `MixingSurface.app` here, and that may be the copy in use. Copy the project to `$TMPDIR` and build, test and release there, then copy back the source, `VERSION` and `updates/`, never the app. It's updated from GitHub, in the app.

`./build.sh` makes `MixingSurface.app` next to it.

Don't publish every small step (asked for on 2026-12-13): build and test here, and release when asked or when there's a real update to install.

`./release.sh` writes `updates/`. The updater reads `updates/latest.json` from `main` in the public repo, so a push to `main` is a release. This folder has no `.git`: clone the repo somewhere temporary, copy the files across, commit and push from there.

Don't install builds on the owner's laptop. Push them; the app updates itself.

## 5. How it works

| File | Job |
|---|---|
| `Params.swift` | SQ NRPN numbers. All 2,024 were compared with the PDF; none differed. |
| `Mixer.swift` | What each mixer family has, and every way the CQ differs. `Tests/cq_params.txt` holds all the CQ document's numbers, and the tests compare against it. |
| `Levels.swift` | dB tables, linear/audio taper, taper detection, pan |
| `MIDIParser.swift` | Byte stream to messages; NRPN read and write |
| `Surface.swift` | Mackie messages; `SurfacePainter` sends only changes |
| `Controller.swift` | All the logic, with no I/O, so tests can drive it |
| `Finder.swift` | Finds mixers on the network by name (`MixerFinder`), and the Mixer menu that lists them (`MixerPicker`) |
| `Link.swift` | TCP to the mixer, port 51325, reconnecting |
| `Native.swift` | The mixers' own protocol, TCP 51326 (section 9): connecting, snapshots, meters. `NativeRequest` is the full list of what it can send. |
| `MixerControl.swift` | Every EQ, gate, compressor, high-pass and graphic EQ setting: its range, its words, and where each mixer keeps it |
| `ControlTest.swift`, `SoloTest.swift`, `SelectTest.swift` | `--sq-select-test` (selects an input, as its Sel key would), `--sq-control-test`, `--cq-control-test`, `--sq-solo-test`, `--cq-solo-test`: move one setting or solo on a real mixer and put it back |
| `Watch.swift`, `tools/cq_watch.py` | `--sq-watch` and the CQ listener: print what a mixer announces while someone moves things in MixPad |
| `Probe.swift` | `--sq-probe`, `--cq-probe`: checks that protocol on a real mixer, reading only, and saves what it sent |
| `SurfaceMIDI.swift` | CoreMIDI port for the Extender |
| `VirtualSurfaceWindow.swift` | On-screen X-Touch Extender window (drives the same `Controller` events and `StripView` / meters as the hardware) |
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

- Extender in MC mode: device ID 15 (hex) for the displays, the 72 (hex) colour message, touch notes 104–111. From general Mackie/X-Touch knowledge, not a Behringer document.
- The CQ document says it announces changes made on the unit or in its app. Whether the SQ does too, and whether either echoes what it's sent. The app copes either way.
- Whether CQ firmware after 1.2 changed anything from Issue 4. No later document turned up.
- Whether SQ firmware 1.6 changed anything from Issue 5. Allen & Heath's 1.6 article couldn't be read (HTTP 403).

## 8. Do not

- Send a level on connect, on a layer change or from an untouched fader.
- Turn SOLO → SoftKeys on by default; a SoftKey can recall a scene.
- Let the CQ switch to linear taper by itself. 0 dB in linear numbers is about +6 on audio taper.
- Show an alert inside a `DispatchQueue.main` block; it freezes the faders. Use `outsideMainQueue`.
- Draw text with `(str as NSString).draw(in:withAttributes:)` inside `NSView.draw(_:)` (especially with `NSFont.monospacedSystemFont`); on macOS 26 it can throw `NSInvalidArgumentException` inside CoreText `TAttributes::ApplyFont`. Use `NSTextField(labelWithString:)` subviews instead.
- Add a message that changes something to `NativeRequest`, until that control has been checked on a real mixer. So far that's solo and everything in `MixerControl` on an input, an aux or LR of an SQ-5, and solo plus every implemented CQ setting on an input, LR and Out 1 of a CQ-18T (section 9). Don't publish a new one before its check.
- Reuse or renumber an `MS-` code. New ones go in `Errors.swift` and `ERRORS.md`.

## 9. Full control, like MixPad or Mixing Station (started: names, colours, meters, solo, EQ/gate/comp switches)

The documented MIDI protocol stops at levels, mutes, pans, sends, scenes and SoftKeys. The rest needs the private protocol MixPad uses (TCP 51326 plus UDP). **Everything learned about it is in `PROTOCOL.md`: read that before touching `Native.swift`, `MixerControl.swift`, `Watch.swift` or `tools/cq_watch.py`**, and add new findings there, not here.

- **SQ:** all 26 input settings in `MixerControl` have been checked on a real SQ-5. Auxes and LR can be opened too, with the graphic EQ and the LF and HF width and shape: checked on the SQ-5 on 2026-12-13. Aux compressors are shown but locked.
- **SQ selecting (v0.13):** a short press on SELECT selects the strip's channel on the mixer and a hold (0.5 s) does sends on faders. The light follows the mixer's own word, and the bus with its sends on the faders blinks. Opening a channel selects it, and SELECT moves an open channel's knobs along. The mixer's own Sel keys only move the light. On a CQ SELECT still does sends on a press: nobody has seen a CQ share its selection.
- **CQ:** the app shows names, all 6 colours (orange mapped to yellow), meters (inputs, ST, USB, Bluetooth, outputs 1-6, FX returns 1-4 and LR), live solo (Listen) via UDP `0A` + toggle, and opens inputs 1-16, outputs and LR on the knobs, while it keeps the one place the CQ has for a computer. On a real CQ-18T on 2026-12-13, reading and writing were checked for all `MixerControl` settings (`--cq-probe`, `--cq-control-test` on input 8, LR, and Out 1), solo (`--cq-solo-test` on input 8, verified visually and via UDP `0A`), all colours, and meters (input 1, ST, Bluetooth, Out 1-6, FX 1-4, LR). CQ-18T has no graphic EQ. Output compressors are locked like an SQ's auxes.
- The SQ and CQ share `MixerSnapshot`, `MixerControl`, `NativeReader` and the test tools; what differs is in `NativeMap`, `place(_:)`, `NativeHandshake` and `MixerControl.onCQ`. `Tests/fake_cq_native.py` is the pretend CQ.
- Never move an aux compressor without asking: on the SQ-5 used for testing they're in-ear limiters.
- Captures hold channel names and the mixer's user profiles: never commit, share or quote one.

Next: one control at a time, checked against MixPad: what isn't known on the CQ yet, then preamp gain last. Add each to `MixerControl` and try it with `--sq-control-test` or `--cq-control-test`. Ask before trying any of them on a real mixer. Keep MIDI for the faders until the private link has proved itself. Ask before anything that switches 48V or jumps preamp gain.

## 10. Without a laptop (waiting for the Extender)

The goal is the Extender on an iPad, or straight on the network. **Decided 2026-12-13:** when the Extender arrives, build the iPad app and test the Ethernet connection. Until then, work only on the Mac app.

When it arrives: first section 6 over USB on the Mac, then the same over Ethernet (RTP-MIDI in Audio MIDI Setup), then the iPad app.

- **iPad:** checked against the iOS 27.2 SDK. Everything that talks to the mixer and the Extender (`Bridge`, `Controller`, `Link`, `Native`, `SurfaceMIDI` and the rest) compiles unchanged. `Errors.swift`, `SettingsWindow.swift`, `VirtualSurfaceWindow.swift`, `Updater.swift` and `main.swift` are Mac-only and need iPad versions. Not tried on a real iPad.
- Behringer calls the Extender class-compliant over USB, for macOS and Windows; nothing found that confirms iPadOS.
- iPadOS pauses apps that aren't on screen, so plan for running side by side with MixPad.
- Installing from Xcode with a free Apple account lasts 7 days; a paid developer account (US$99 a year) makes it a year. The self-updater can't work on an iPad.
- **Network:** the Extender's Ethernet port carries RTP-MIDI, meant for DAWs. The SQ and CQ don't understand it, so something still has to translate. Users report it working with Logic, but with sessions that need reconnecting after sleep. Try USB first.
