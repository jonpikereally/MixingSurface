# MixingSurface

## 1. What this is

Menu bar app: Behringer X-Touch Extender (USB, Mackie mode) controls an Allen & Heath SQ or CQ, one at a time (bought for an SQ-Rack and a CQ-18T). Swift + AppKit, `swiftc`, no packages. If it stops, the mix stays as it is and the mixer's own screen still works.

**Status 2026-12-13: v0.8, built and tested against pretend mixers only. Never run with a real SQ, CQ or Extender (it was on order). Not for a gig until section 6 passes.**

## 2. Where it runs

| | |
|---|---|
| Production | Mac app, Apple silicon, macOS 13+, bundle `com.jonpike.mixingsurface` |
| Repo | github.com/jonpikereally/MixingSurface (public) |
| Source of truth | This folder |
| Settings | UserDefaults `readsNames` and `showsMeters` (both on by default), `mixer` (sq or cq), `mixerAddress`, `midiChannel`, `faderLaw`, `extenderPort`; the CQ's end in `-cq`. Layers in `~/Library/Application Support/MixingSurface/`: `layout.json` and `layout-cq.json` |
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
- Add a message that changes something to `NativeRequest`, until that control has been checked on a real mixer. Solo and the EQ, gate and compressor switches are the only ones so far.
- Reuse or renumber an `MS-` code. New ones go in `Errors.swift` and `ERRORS.md`.

## 9. Full control, like MixPad or Mixing Station (started: names, colours, meters, solo, EQ/gate/comp switches)

The documented MIDI protocol stops at levels, mutes, pans, sends, scenes and SoftKeys. EQ, dynamics, preamps, names and meters need the private protocol MixPad uses (TCP 51326 plus UDP). Allen & Heath doesn't publish it and a firmware update could change it. Checked 2026-12-13:

| | Already mapped by others | Not mapped |
|---|---|---|
| SQ | Preamp gain, trim, pad, 48V, polarity, delay, HPF, gate, compressor, 4-band PEQ, inserts, PAFL, mute groups, scenes, talkback, names, colours | FX settings. Meters weren't either; we worked out inputs and LR ourselves (below). No mention of GEQ. Reading values on connect is only partly worked out. |
| CQ | Names, faders, mutes, input and output meters (tested by its author on a CQ-20B) | Everything else. Needs captures of CQ MixPad talking to a real CQ. |

- SQ source: https://github.com/hrueger/allen-heath-sq-tools (MIT), `packages/sq-api/FEATURES.md`. Worked out on an SQ-5 with firmware 1.6; not confirmed on an SQ-Rack (our own checks on an SQ-5 are below). It disagrees with itself in places (compressor ratio codes run both ways), so check each control.
- Where it came from: its README says network captures only, but comments in `buffer.ts` and `discovery.ts` cite decompiled Java. Our code was written from the message format, copies none of theirs, and leaves out mixer discovery, which came from there.
- CQ source: https://github.com/jskeet/DemoCode, `DigiMixer/DigiMixer.CqSeries` (Apache 2.0).

Done: connect, read one snapshot of every value, show names and colours, leave (v0.3, v0.4).

**Checked on a real SQ-5 on 2026-12-13** with `--sq-probe` (version bytes `01 01 06 01 0A 13`):

- The snapshot is 97376 bytes, as in the notes. Names are right, and levels agree with documented MIDI on every channel that answers. No channel was muted, so the mute bit is only checked for "not muted".
- Colour: after the 16-byte name come R, G, B, 0, then 1 if a colour was picked. The eight SQ colours are the Extender's eight.
- MIDI doesn't answer for the right half of a stereo pair, or for auxes beyond the mixer's bus setup. Asking again doesn't help. Those strips show "...".
- The mixer sends a whole new snapshot about once a second, after each `03`. So `03` may be "send me everything" and not only a keepalive. While the Extender is plugged in the app keeps the connection open for meters (`NativeReader.keeps`), so names and colours follow changes within a second; without it, it reads once and leaves.
- Meters arrive by UDP, six kinds (06 07 09 16 17 18), each about 25 times a second: `7F kind length32`, then 16-bit values, 0x8000 = 0 dB, 256 per dB, and -110 for silence. Worked out by playing music into one stereo channel:
  - **16** (the one the app uses): threes of left, both sides, unused. Threes 0-47 are the inputs, 72 and 73 are LR left and right, all before the fader. 48-71 are the 12 mixes, left and right, **groups first, then auxes**: with 4 groups and 8 auxes, aux 1 is at 56 and 57, aux 2 at 58 and 59 (checked with a 0 dB and a -10 dB send). The app uses byte 65 (below) for how many auxes there are, and shows no aux meters if the numbers don't add up. From value 322 on it's the RTA.
  - **18**: the same threes, as a peak hold of about half a second.
  - **06**: 48 inputs x 11 values. 0-5 are this side, 6-7 both sides, all before the fader; 8-10 look like gain reduction.
  - **07**: 32 blocks of 9, left and right of each bus. Blocks 24 and 25 are LR: values 1-5 are before its fader, 6 after it, 7 both sides.
  - **17**: one slower value per input, about 5 dB under the peak.
- Bus setup: near the start of the snapshot, bytes 61-69 read `04 04 00 00 08 00 03 01 01` on a mixer with 4 groups, 8 auxes and 3 matrices. Byte 65 looks like the aux count. Seen on one setup only.
- Places: groups 48-4B, auxes from 58, FX sends 6B-6E, LR 68, matrices 73-75 (hex), from the mixer's own list of strips at byte 96.
- The mute bit (block +332, bit 1) is checked: one muted input read `FA`, all the others `F8`.
- Message `15`, sent while connecting, holds the mixer's user profiles. The saved capture includes it, so never share or commit one.
- FX units are in kind 07: eight units of 18 values from 468. In unit 1, values 0-2 follow what goes in and 3 and 4 come out as FX return 1 left and right (the reverb matched what it added to two auxes). All four are checked: a tone sent to FX 1-4 at 0, -5.8, -10.3 and -15.2 dB read 1.6, -4.0, -8.7 and -13.4 going in, with a return from each.
- Scale: a tone raised in steps read up to +4.5 dB with nothing clipping, so 0 dB isn't full scale. Allen & Heath's support pages say 0 dB on the meters is -18 dBFS and the Pk light is at -3 dBFS, so `MCU.meterStep` lights clip at +15. Seeing the Extender's clip light and the SQ's Pk light come on together is **not checked**.

**Solo (PAFL), the first control that writes (v0.7).** `F7 08 15 0C <place> 00 <1 or 0> 00`. Switched on and off for ST3 on the SQ-5: it lit on the mixer and was heard in the headphones.

- The mixer doesn't answer whoever sent it, and solo isn't in the snapshot. It does tell every other connected app, with the same 8 bytes, so the app lights its SOLO button when it sends, and follows other apps from those messages.
- The PAFL bus is in meter kind 07 from value 288: left at 289 and 301, right at 295 and 307, then its RTA from about 341 (a 1 kHz tone peaked at 353). All -110 while nothing is soloed, so it can tell that *something* is soloed, but not what.
- **Not checked:** soloing anything but an input (auxes, FX returns and LR use the same message and should work); what the mixer's own PAFL keys send; whether an app that connects while a solo is on is told about it.
- `--sq-solo-test <address> <channel id>` switches one solo on for 3 seconds and off, and listens on a second connection for the mixer passing it on. Passing it on isn't proof the light came on, so look at the mixer too. The shortened version that's in the app now has only run against the pretend SQ.

**EQ, gate and compressor on/off (v0.8).** Flipped one at a time on ST3 on the SQ-5 and put back; each time only the expected byte changed and the rest of the snapshot stayed the same.

| | Message (`<v>` is 1 or 0) | In the channel's block |
|---|---|---|
| EQ | `F7 38 11 1A <place> 00 <v> 00` | +173 |
| Gate | `F7 08 0F 0C <place> 00 <v> 00` | +121 |
| Compressor | `F7 08 13 0C <place> 00 <v> 00` | +302 |

- Like solo, the mixer passes the same bytes to every other app and doesn't answer the sender. Unlike solo, the snapshot has them, so the app takes its state from there and only switches from a state the mixer has reported.
- Holding a knob for half a second opens the channel (`Controller.opened`). Because of that the pan centres when the knob is let go, not when it's pressed (on an SQ).
- Offered on inputs only, the one kind tried. Other places have these bytes too, but FX returns and mixes don't all have a gate or compressor, so try each kind first.
- `--sq-switch-test <address> <channel id> <eq|gate|comp>...` flips each for 3 seconds, puts it back, checks the whole snapshot and stops at the first surprise.

Still to do on an SQ-Rack: the same probe (PA down, MixingSurface quit).

`MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe <address> [MIDI channel]`

- MS-208 means its snapshot is a different size, so the positions have to be worked out again from the saved file.
- The saved file (`~/Library/Logs/MixingSurface-probe-….txt`, one line per message: seconds, tcp kind or udp, hex) holds channel names: never commit one.

Next: one control at a time, checked against MixPad. Next are continuous ones on the open channel's knobs: gate and compressor threshold, then HPF, then EQ bands. Ask before trying any of them on a real mixer. Keep MIDI for the faders until the private link has proved itself. Ask before anything that switches 48V or jumps preamp gain.
