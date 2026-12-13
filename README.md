# MixingSurface

A Mac menu bar app that turns a Behringer X-Touch Extender into a fader surface for an Allen & Heath SQ mixer, including the faderless SQ-Rack.

Extender ⇄ USB ⇄ Mac ⇄ network ⇄ SQ

Needs an Apple silicon Mac with macOS 13 or later, and SQ firmware 1.5.0 or later.

> **Early version.** It passes its tests against a pretend mixer, but hasn't been run with a real mixer or a real Extender yet. Don't rely on it for a show.

## Set up

1. **Extender:** hold SELECT on channel 1 while switching it on. Set it to **MC** mode and the **USB** interface, then connect it to the Mac by USB.
2. **Network:** put the Mac on the same network as the SQ. Use a cable if you can.
3. **SQ:** on Utility → General → MIDI, note the MIDI channel.
4. **App:** open Settings… from the SQ menu bar item. Enter the SQ's IP address and the MIDI channel.

If macOS asks about the local network, allow it.

## What the controls do

| Control | Does |
|---|---|
| Fader | The strip's level, or its send when a bus is picked. The motors follow the mixer. |
| MUTE | Mutes the channel |
| Knob | Pan or balance; press for centre |
| REC 1–8 | Picks the layer (the lit button is the current one) |
| SELECT 1–8 | Puts that bus's sends on the faders, and its master on the LR strip. Press again for the main mix. |
| SOLO 1–8 | Nothing, or the mixer's SoftKeys 1–8 if you turn that on in Settings |
| Display | Name on top, level in dB below |

Each of the 8 layers has 8 strips: any input, group, FX return, LR, aux, FX send, matrix or DCA. The standard layers put LR on fader 8.

## Safety

- The mixer is always right. Connecting, changing layer or picking a bus never sends a level.
- A fader sends only while a finger is on it, and only after the mixer has said where that level is.
- If a strip changes job under your finger, lift it before it controls the new channel.

## Limits

These come from the SQ's MIDI protocol, which doesn't include them:

- no channel names from the mixer (type them in Settings)
- no meters
- no PAFL/solo

## Test and build

```
./test.sh
./build.sh
```

`Tests/fake_sq.py` is a pretend SQ. Run it, set the address to 127.0.0.1, and you can try an Extender with no mixer.

Errors are listed in [ERRORS.md](ERRORS.md). Not affiliated with Allen & Heath or Behringer.
