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
| Knob | Pan or balance; press for centre |
| REC 1–8 | Picks the layer (the lit button is the current one) |
| SELECT 1–8 | Puts that bus's sends on the faders, and its master on the LR strip. Press again for the main mix. |
| SOLO 1–8 | Nothing, or the mixer's SoftKeys if you turn that on in Settings (1–8 on an SQ, 1–3 on a CQ) |
| Display | Name on top, level in dB below |

Each of the 8 layers has 8 strips: any input, group, FX return, LR, aux, FX send, matrix or DCA on an SQ; any input, ST, USB, BT, FX, output or DCA on a CQ. The standard layers put LR on fader 8.

## Safety

- The mixer is always right. Connecting, changing layer or picking a bus never sends a level.
- A fader sends only while a finger is on it, and only after the mixer has said where that level is.
- If a strip changes job under your finger, lift it before it controls the new channel.

## Limits

These come from the mixers' MIDI protocols, which don't include them:

- no channel names (type them in Settings, or on an SQ see below)
- no meters
- no PAFL/solo

A CQ accepts only one network MIDI connection at a time, so close Allen & Heath's MIDI Control app or anything else using it. On a CQ, pan to a pair of outputs works when they're linked and Follow Main LR Pan is off.

## Channel names from an SQ (new, not yet tried on a real mixer)

Turn on "Read channel names from the SQ" in Settings and the displays show the mixer's own names. A name typed in Settings wins. This uses the SQ's undocumented control protocol, the one SQ MixPad uses. The app only reads from it, connects for a moment and leaves.

To check it on your mixer first, with MixingSurface quit:

```
MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe 192.168.1.60
```

Use your SQ's address, and add the MIDI channel if it isn't 1. It changes nothing on the mixer. It lists the names it found, compares levels and mutes with the documented MIDI protocol, and saves what the mixer sent to `~/Library/Logs`. That file includes your channel names, so look before you share it.

The message format comes from the notes in [allen-heath-sq-tools](https://github.com/hrueger/allen-heath-sq-tools) (MIT).

## Test and build

```
./test.sh
./build.sh
```

`Tests/fake_mixer.py` is a pretend SQ, or a CQ with `--cq`. Run it, set the address to 127.0.0.1, and you can try an Extender with no mixer.

Errors are listed in [ERRORS.md](ERRORS.md). Not affiliated with Allen & Heath or Behringer.
