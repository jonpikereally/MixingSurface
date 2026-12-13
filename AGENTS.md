# MixingSurface

## 1. What this is

Menu bar app: Behringer X-Touch Extender (USB, Mackie mode) controls an Allen & Heath SQ or CQ, one at a time (bought for an SQ-Rack and a CQ-18T). Swift + AppKit, `swiftc`, no packages. If it stops, the mix stays as it is and the mixer's own screen still works.

**Status 2026-12-13: v0.3, built and tested against pretend mixers only. Never run with a real SQ, CQ or Extender (it was on order). Not for a gig until section 6 passes.**

## 2. Where it runs

| | |
|---|---|
| Production | Mac app, Apple silicon, macOS 13+, bundle `com.jonpike.mixingsurface` |
| Repo | github.com/jonpikereally/MixingSurface (public) |
| Source of truth | This folder |
| Settings | UserDefaults `readsNames` (off by default), `mixer` (sq or cq), `mixerAddress`, `midiChannel`, `faderLaw`, `extenderPort`; the CQ's end in `-cq`. Layers in `~/Library/Application Support/MixingSurface/`: `layout.json` and `layout-cq.json` |
| Log | `~/Library/Logs/MixingSurface.log` |

## 3. Requirements

Xcode Command Line Tools and python3. Builds and tests run in Claude Code's sandbox, which has no MIDI ports, so anything with the real Extender needs a normal terminal.

## 4. Build, test, release

`./test.sh` (offline checks, then TCP against `Tests/fake_mixer.py` as an SQ in both tapers and as a CQ, then the SQ's own protocol against `Tests/fake_sq_native.py` (which fails the run if the app sends anything but a read request), then the whole bridge with each; needs ports 51325 and 51326 free).

`./build.sh` makes `MixingSurface.app` here.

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
| `Link.swift` | TCP to the mixer, port 51325, reconnecting |
| `Native.swift` | Reads the SQ's own protocol, TCP 51326 (section 9). Can't send a change: `NativeRequest` is the full list of what it can say. |
| `Probe.swift` | `--sq-probe`: checks that protocol on a real SQ and saves what the mixer sent |
| `SurfaceMIDI.swift` | CoreMIDI port for the Extender |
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
5. Mute, pan, REC layers, SELECT sends, then recall a scene.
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
- Add a message that changes something to `NativeRequest`, until that control has been checked on a real mixer.
- Reuse or renumber an `MS-` code. New ones go in `Errors.swift` and `ERRORS.md`.

## 9. Full control, like MixPad or Mixing Station (started: reading names)

The documented MIDI protocol stops at levels, mutes, pans, sends, scenes and SoftKeys. EQ, dynamics, preamps, names and meters need the private protocol MixPad uses (TCP 51326 plus UDP). Allen & Heath doesn't publish it and a firmware update could change it. Checked 2026-12-13:

| | Already mapped by others | Not mapped |
|---|---|---|
| SQ | Preamp gain, trim, pad, 48V, polarity, delay, HPF, gate, compressor, 4-band PEQ, inserts, PAFL, mute groups, scenes, talkback, names, colours | Meters (format unknown), FX settings. No mention of GEQ. Reading values on connect is only partly worked out. |
| CQ | Names, faders, mutes, input and output meters (tested by its author on a CQ-20B) | Everything else. Needs captures of CQ MixPad talking to a real CQ. |

- SQ source: https://github.com/hrueger/allen-heath-sq-tools (MIT), `packages/sq-api/FEATURES.md`. Worked out on an SQ-5 with firmware 1.6; not confirmed on an SQ-Rack. It disagrees with itself in places (compressor ratio codes run both ways), so check each control.
- Where it came from: its README says network captures only, but comments in `buffer.ts` and `discovery.ts` cite decompiled Java. Our code was written from the message format, copies none of theirs, and leaves out mixer discovery, which came from there.
- CQ source: https://github.com/jskeet/DemoCode, `DigiMixer/DigiMixer.CqSeries` (Apache 2.0).

Done in v0.3: connect, read one snapshot of every value, show the names, leave. Tested against a pretend SQ only.

**Next step: run the probe on the real SQ-Rack** (PA down, MixingSurface quit):

`MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe <address> [MIDI channel]`

- "65 of 65 match" means the snapshot's positions are right on this mixer and firmware. Then turn on Settings → Read channel names.
- MS-208 means its snapshot is a different size, so the positions have to be worked out again from the saved file.
- The saved file (`~/Library/Logs/MixingSurface-probe-….txt`, one line per message: seconds, tcp kind or udp, hex) is what to use for meters and colours. It holds channel names: never commit one.

Then: meters and colours, then one control at a time, checked against MixPad. Start with PAFL and the compressor and gate switches, which are easy to see and undo. Keep MIDI for the faders until the private link has proved itself. Ask before anything that switches 48V or jumps preamp gain.
