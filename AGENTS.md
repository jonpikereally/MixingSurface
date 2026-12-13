# MixingSurface

## 1. What this is

Menu bar app: Behringer X-Touch Extender (USB, Mackie mode) controls an Allen & Heath SQ (SQ-Rack, so the SQ-5 can stay home). Swift + AppKit, `swiftc`, no packages. If it stops, the mix stays as it is and the SQ's own screen still works.

**Status 2026-12-13: built and tested against a pretend mixer only. Never run with a real SQ or a real Extender (it was on order). Not for a gig until section 6 passes.**

## 2. Where it runs

| | |
|---|---|
| Production | Mac app, Apple silicon, macOS 13+, bundle `com.jonpike.mixingsurface` |
| Repo | github.com/jonpikereally/MixingSurface (public) |
| Source of truth | This folder |
| Settings | UserDefaults `mixerAddress`, `midiChannel`, `faderLaw`, `extenderPort`; layers in `~/Library/Application Support/MixingSurface/layout.json` |
| Log | `~/Library/Logs/MixingSurface.log` |

## 3. Requirements

Xcode Command Line Tools and python3. Builds and tests run in Claude Code's sandbox, which has no MIDI ports, so anything with the real Extender needs a normal terminal.

## 4. Build, test, release

`./test.sh` (offline checks, then TCP against `Tests/fake_sq.py` in both tapers, then the whole bridge; needs port 51325 free).

`./build.sh` makes `MixingSurface.app` here.

`./release.sh` writes `updates/`. The updater reads `updates/latest.json` from `main` in the public repo, so a push to `main` is a release. This folder has no `.git`: clone the repo somewhere temporary, copy the files across, commit and push from there.

Don't install builds on the owner's laptop. Push them; the app updates itself.

## 5. How it works

| File | Job |
|---|---|
| `Params.swift` | NRPN numbers. All 2,024 were compared with the PDF; none differed. |
| `Levels.swift` | dB tables, linear/audio taper, taper detection, pan |
| `MIDIParser.swift` | Byte stream to messages; NRPN read and write |
| `Surface.swift` | Mackie messages; `SurfacePainter` sends only changes |
| `Controller.swift` | All the logic, with no I/O, so tests can drive it |
| `Link.swift` | TCP to the SQ, port 51325, reconnecting |
| `SurfaceMIDI.swift` | CoreMIDI port for the Extender |
| `Bridge.swift` | Joins them; error reporting |

Protocol source: Allen & Heath "SQ MIDI Protocol" Issue 5 (firmware 1.5.0+): https://www.allen-heath.com/content/uploads/2023/11/SQ-MIDI-Protocol-Issue5.pdf

- Visible strips are read again every 2 s, which also catches scene recalls and dead connections.
- A level just sent is held for 0.35 s so older answers can't fight the finger, then read back.
- Automatic taper assumes audio until a linear value shows up. Audio numbers are lower for the same dB, so a wrong guess can only come out quieter. Keep it that way.

## 6. First test with the real gear

PA and headphones **off or down**. In order:

1. `MixingSurface.app/Contents/MacOS/MixingSurface --ports` finds the Extender; `--monitor` shows `touch`, `fader`, `mute`… when you use it. `(not used)` on a fader touch means the Mackie note numbers are wrong for this firmware.
2. Connect the SQ. Faders should go to the mixer's levels and nothing on the mixer should change.
3. Move one fader to 0 dB, then -20. The SQ should agree at 0. The PDF's -20 example and its table differ by about 0.6 dB, so note which the mixer matches.
4. Move a fader on the mixer (screen or MixPad); the motor follows.
5. Mute, pan, REC layers, SELECT sends, then recall a scene.
6. Use the MC6 PRO at the same time. The SQ may allow only one network MIDI connection (MS-206).
7. Pull the network cable for 10 s, then the Extender's USB. Both should come back with no level changes.

## 7. Not confirmed

- Extender in MC mode: device ID 15 (hex) for the displays, the 72 (hex) colour message, touch notes 104–111. From general Mackie/X-Touch knowledge, not a Behringer document.
- Whether the SQ announces every change, and whether it echoes what it's sent. The app copes either way.
- Whether SQ firmware 1.6 changed anything from Issue 5. Allen & Heath's 1.6 article couldn't be read (HTTP 403).

## 8. Do not

- Send a level on connect, on a layer change or from an untouched fader.
- Turn SOLO → SoftKeys on by default; a SoftKey can recall a scene.
- Show an alert inside a `DispatchQueue.main` block; it freezes the faders. Use `outsideMainQueue`.
- Reuse or renumber an `MS-` code. New ones go in `Errors.swift` and `ERRORS.md`.
