# MixingSurface

A Mac menu bar app that turns a Behringer X-Touch Extender into a fader surface for an Allen & Heath **SQ** (SQ-5, SQ-6, SQ-7, SQ-Rack) or **CQ** (CQ-12T, CQ-18T, CQ-20B).

Extender ⇄ USB ⇄ Mac ⇄ network ⇄ mixer

Needs an Apple silicon Mac with macOS 13 or later, and a mixer on SQ firmware 1.5.0 or CQ firmware 1.2.0, or later.

> **Early version.** It passes its tests against a pretend mixer, but hasn't been run with a real mixer or a real Extender yet. Don't rely on it for a show.

## Set up

1. **Extender:** hold SELECT on channel 1 while switching it on. Set it to **MC** mode and the **USB** interface, then connect it to the Mac by USB.
2. **Network:** put the Mac on the same network as the mixer. Use a cable if you can.
3. **App:** open Settings… from the app's menu bar item (it says SQ or CQ). Pick the mixer and enter its IP address.
4. **SQ only:** set the MIDI channel to match the mixer's, under Utility → General → MIDI. A CQ always uses channel 1.

The app controls one mixer at a time. Switch under Mixer in the menu; each mixer keeps its own address, layers and names.

If macOS asks about the local network, allow it.

## What the controls do

| Control | Does |
|---|---|
| Fader | The strip's level, or its send when a bus is picked. The motors follow the mixer. |
| MUTE | Mutes the channel |
| Knob | Pan or balance; press for centre. On an SQ, hold it for half a second to open that channel (below). |
| REC 1–8 | Picks the layer (the lit button is the current one) |
| SELECT 1–8 | Puts that bus's sends on the faders, and its master on the LR strip. Press again for the main mix. |
| SOLO 1–8 | Solos (PAFL) the strip's channel on an SQ; press again to stop. Or presses the mixer's SoftKeys if you turn that on in Settings (1–8 on an SQ, 1–3 on a CQ). |
| Display | Name on top, level in dB below |

Each of the 8 layers has 8 strips: any input, group, FX return, LR, aux, FX send, matrix or DCA on an SQ; any input, ST, USB, BT, FX, output or DCA on a CQ. The standard layers put LR on fader 8.

## Opening one channel (SQ inputs)

Hold an input's knob for half a second. All eight knobs then belong to that channel:

| Knob | Turn | Press |
|---|---|---|
| 1 | Next or previous page | Go back |
| 2 | High-pass frequency | High-pass on or off |
| 3 | Gate threshold | Gate on or off |
| 4 | Compressor threshold | Compressor on or off |
| 5-8 | EQ band (LF, LM, HM, HF): gain | Frequency, then width (LM and HM only), then gain again. Hold for the whole EQ on or off. |

Page 2 is the high-pass and gate, page 3 the compressor. Knob 1's ring shows which page you're on.

| Knob | Page 2 | Page 3 |
|---|---|---|
| 2 | High-pass frequency, press for on or off | Compressor threshold, press for on or off |
| 3 | High-pass slope | Ratio |
| 4 | Gate threshold, press for on or off | Attack |
| 5 | Gate depth | Release |
| 6 | Gate attack | Make-up gain |
| 7 | Gate hold | |
| 8 | Gate release | |

A lit ring means on and shows where it's set; `--` means off. Faders, MUTE and SOLO keep working on the strips they were on, and a touched fader shows its level. Pan is off until you go back. Changing layer or bus goes back too. EQ width is in octaves, so a smaller number is narrower. A ratio or width with `~` in front is an estimate.

## Safety

- The mixer is always right. Connecting, changing layer or picking a bus never sends a level.
- A fader sends only while a finger is on it, and only after the mixer has said where that level is.
- If a strip changes job under your finger, lift it before it controls the new channel.

## Limits

Most of these are things the mixers' MIDI protocols don't include:

- no channel names on a CQ (type them in Settings)
- no meters on a CQ, and on an SQ none for groups, matrices or DCAs
- no solo (PAFL) on a CQ, or for DCAs on an SQ
- a solo that was already on when the app connected doesn't light its SOLO button; the first press lights it and the next switches it off

A CQ accepts only one network MIDI connection at a time, so close Allen & Heath's MIDI Control app or anything else using it. On a CQ, pan to a pair of outputs works when they're linked and Follow Main LR Pan is off.

## What uses the SQ's own protocol

The displays show the mixer's own names and colours, and the Extender's meters show the level of inputs, auxes, FX returns and LR, before the fader. The clip light comes on at the same level as the SQ's own Pk light. What you set in Settings wins, and you can turn each of these off there. It uses the SQ's undocumented control protocol, the one SQ MixPad uses. Solo and the settings above are all the app changes over it; the rest is reading. While the Extender is plugged in it keeps one of the mixer's app connections open; otherwise it connects for a moment and leaves. Reading, and those messages on an input, are checked on an SQ-5; not yet on an SQ-Rack, which should be the same.

Quitting the app or unplugging the Extender leaves solos as they are.

To check your own mixer, with MixingSurface quit:

```
MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe 192.168.1.60
```

Use your SQ's address. It changes nothing on the mixer. It finds the MIDI channel, lists the names, colours and loudest levels, compares levels and mutes with the documented MIDI protocol, and saves what the mixer sent to `~/Library/Logs`. That file includes your channel names and the mixer's user profiles, so don't share it.

The message format comes from the notes in [allen-heath-sq-tools](https://github.com/hrueger/allen-heath-sq-tools) (MIT).

## Test and build

```
./test.sh
./build.sh
```

`Tests/fake_mixer.py` is a pretend SQ, or a CQ with `--cq`. Run it, set the address to 127.0.0.1, and you can try an Extender with no mixer.

Errors are listed in [ERRORS.md](ERRORS.md). Not affiliated with Allen & Heath or Behringer.
