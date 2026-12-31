# The mixers' private protocol

What has been worked out about TCP 51326 on the SQ and the CQ, and how each part was checked. Split out of section 9 of `AGENTS.md` to keep that file short.

The documented MIDI protocol stops at levels, mutes, pans, sends, scenes and SoftKeys. EQ, dynamics, preamps, names and meters need the private protocol MixPad uses (TCP 51326 plus UDP). Allen & Heath doesn't publish it and a firmware update could change it. Checked 2026-12-13:

| | Already mapped by others | Not mapped |
|---|---|---|
| SQ | Preamp gain, trim, pad, 48V, polarity, delay, HPF, gate, compressor, 4-band PEQ, inserts, PAFL, mute groups, scenes, talkback, names, colours | FX settings. Meters weren't either; we worked out inputs and LR ourselves (below). No mention of GEQ. Reading values on connect is only partly worked out. |
| CQ | Names, faders, mutes, input and output meters (tested by its author on a CQ-20B) | Everything else. What we worked out is below. |

- SQ source: https://github.com/hrueger/allen-heath-sq-tools (MIT), `packages/sq-api/FEATURES.md`. Worked out on an SQ-5 with firmware 1.6; not confirmed on an SQ-Rack (our own checks on an SQ-5 are below). It disagrees with itself in places (compressor ratio codes run both ways), so check each control.
- Where it came from: its README says network captures only, but comments in `buffer.ts` and `discovery.ts` cite decompiled Java. Our code was written from the message format, copies none of theirs, and leaves out mixer discovery, which came from there.
- CQ source: https://github.com/jskeet/DemoCode, `DigiMixer/DigiMixer.CqSeries` (Apache 2.0).

Done: connect, read one snapshot of every value, show names and colours, leave (v0.3, v0.4).

**Checked on a real SQ-5 on 2026-12-13** with `--sq-probe` (version bytes `01 01 06 01 0A 13`):

- The snapshot is 97376 bytes, as in the notes. Names are right, and levels agree with documented MIDI on every channel that answers. No channel was muted, so the mute bit is only checked for "not muted".
- Colour: after the 16-byte name come R, G, B, 0, then 1 if a colour was picked. The eight SQ colours are the Extender's eight.
- MIDI doesn't answer for the right half of a stereo pair, or for auxes beyond the mixer's bus setup. Asking again doesn't help.
- Stereo inputs: bytes 72-74 are one bit for each pair, lowest first (byte 72, bit 4 is inputs 9 and 10). On one setup the ten that were on were exactly the ten right halves MIDI never answers for, and the other 14 were off. Linking 9 and 10 on the mixer switched that one bit on and no other.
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

**Sel buttons and layers on the mixer's surface (SQ-5, 2026-12-13).** Each Sel press tells every connected app two things:

| | Message | Notes |
|---|---|---|
| Which strip and channel | `F7 08 09 0C <strip> 00 01 <place>` | Strip counts from 0 on the current layer. The place is the channel's own, so the first strip of another layer gave `10` (Ip 17) |
| The selected channel | `F7 34 34 0C 01 <place> 01 00` | Follows within a tenth of a second. `FF` when an FX send (`6B`) was selected |
| Layer | `F7 08 09 0E <layer> 00 00 00` | Layer counts from 0 |

- Heard for inputs 1, 2, 5 and 17, Aux 1 (`58`), FX send 1 (`6B`) and LR (`68`). FX returns not tried.
- Opening inputs 3 and 10 in MixPad on an iPad sent nothing to other apps.
- SQ MixPad has Setup > MixPad > **Follow SQ Channel Select** and **Follow SQ Mix Select**. With them on, it opens the channel selected on the mixer.
- **An app can send it.** `F7 08 09 0C 02 00 01 02` (strip 3, input 3) sent with `--sq-select-test` was answered, to the sender, with `F7 34 34 0C 01 02 01 00`, as a real Sel press is. Input 3 was seen selected on the mixer, and no setting changed. The app's SELECT buttons send this, and light from the answer.
- **Only the strip counts (SQ-Rack, 2026-12-14).** The SQ selects whatever is on that strip of the layer it's showing, whatever place the message names. Showing layer B, it answered Ip 3 from strip 3 with Ip 19, Ip 3 from strip 10 with Ip 26, Ip 20 from strip 4 with Ip 20, and Ip 1 from strip 1 with Ip 17. So a channel can only be selected while the SQ shows a layer it's on. The app (`SQLayerGuess`) works out which layer that is from the layer keys, the Sel keys and the answers to its own selects, sends the channel's strip there, and tries again from the right strip when an answer shows it guessed wrong. Before this it sent the place modulo 16, which only worked on layers A and B as they come.
- The SQ-Rack has layers too, and was showing B; it has no keys to change it with.
- **An app can change the layer (SQ-Rack, 2026-12-14).** `F7 08 09 0E 00 00 00 00` (layer A) sent to the SQ-Rack got no answer, but Ip 3 from strip 3 then selected Ip 3 instead of Ip 19. `F7 08 09 0E 01 00 00 00` put it back on B: strip 1 selected Ip 17 again. Neither was answered or passed back to the sender. The app sends it only when set up for an SQ-Rack, which has no faders to move. The app's own SELECT code, set to SQ-Rack, then moved the rack to A for Ip 3, stayed there for Ip 5, and moved it to B for Ip 20, each selected first time.
- The SQ-Rack's version message was `01 01 06 03 7C 18 00 00 00 06 00 00` and the SQ-5's `01 01 06 01 0A 13 00 00 00 05 00 00` (the CQ-18T's starts `05`), so the first byte is the family and the rest seems to be firmware (1.6.3 against 1.6.1). Nothing the app reads says rack or SQ-5, so the setup says which.
- **Not checked:** selecting FX returns, auxes and LR from the app; whether other apps hear an app's layer change, and whether SQ MixPad with Use SQ Layers follows it; an app changing an SQ-5's layer (never sent: its faders would move). Groups, FX sends and matrices can't be selected from the app yet: their places aren't in `MixerModel.place`.
- The SQ-5 reset a new connection while the app, MixPad on an iPad and our test were already on it, so it seems to take three apps at once.

**The SQ's own layers (Use SQ Layers, 2026-12-14).** SQ MixPad 1.6 has Setup > MixPad > **Use SQ Layers** (in its settings, `followDeskLayers`), besides the two Follow options above. The layers are in the snapshot, read from the SQ-5's saved snapshots:

- 8 tables of 97 bytes from byte 104 (`104 + 97 × layer`): `FF`, then 32 strips (an SQ-7 has 32 faders) of 3 bytes, `<kind> <number> 00`. `00 00 00` is an empty strip.
- Kind `01` is a channel by its place: inputs `00`-`2F` (a stereo pair is its left place only), FX returns `40`-`43`, groups `48` on, auxes `58`-`63`, LR `68`, FX sends `6B`-`6E`, matrices `73`-`75`. Kind `02` is a DCA, counted from 0. The groups, FX sends and matrices are read where the SQ-5's own layers have them, on a mixer with 8 auxes and 4 groups; other bus setups aren't checked.
- The SQ-5 as it starts: A inputs 1-16, B 17-32, C 33-41, 43, 45, 47 (stereo pairs) and FX returns 1-4, D auxes 1-8, groups 1-4 and FX sends 1-4, E LR, matrices 1-3 and DCAs 1-8, F empty. Tables 6 and 7 are empty too: the SQ has layers A to F.
- Which layer is in use isn't in the snapshot that we found, so the app learns it from the next layer key press (`F7 08 09 0E`, above). It never sends that message: the Extender's REC buttons don't change the SQ's own layer.
- **Not checked:** following on the real SQ (only the messages are); an SQ-Rack's layers, which have no keys; kinds other than 1 and 2 (MIDI strips, perhaps), which the app shows as empty.

**EQ, gate and compressor on/off (v0.8).** Flipped one at a time on ST3 on the SQ-5 and put back; each time only the expected byte changed and the rest of the snapshot stayed the same.

| | Message (`<v>` is 1 or 0) | In the channel's block |
|---|---|---|
| EQ | `F7 38 11 1A <place> 00 <v> 00` | +173 |
| Gate | `F7 08 0F 0C <place> 00 <v> 00` | +121 |
| Compressor | `F7 08 13 0C <place> 00 <v> 00` | +302 |

- Like solo, the mixer passes the same bytes to every other app and doesn't answer the sender. Unlike solo, the snapshot has them, so the app takes its state from there and only switches from a state the mixer has reported.
- Holding a knob for half a second opens the channel (`Controller.opened`, `holdTime`). Because of that the pan centres when the knob is let go, not when it's pressed (on an SQ).
- Offered on inputs only, the one kind tried. Other places have these bytes too, but FX returns and mixes don't all have a gate or compressor, so try each kind first.
- `--sq-control-test <address> <channel id> <control>...` moves each setting for 3 seconds (a switch flips, levels go down 6 dB, frequencies up an octave), puts it back, checks the whole snapshot and stops at the first surprise. `compRatio=20` sets one, in the mixer's own units, and leaves it there. `--look` only prints the settings and sends nothing. v0.8 had this as `--sq-switch-test`, for the switches only.

**High-pass, thresholds and EQ bands (v0.9).** `MixerControl.swift` has every message, place and range. All 12 were moved one at a time on ST3 on the SQ-5 on 2026-12-13 and put back: each stored exactly the number sent, changed nothing else, and was passed on to the other app with the same 8 bytes. MixPad's screen showed the same numbers as the app for six of them (282 Hz, +4.5 dB, 63 Hz, 2.5 kHz, 10 kHz, 100 Hz). **Not checked:** that the mixer accepts the ends of each range, and whether it rounds half-dB steps. If it does, the app follows its snapshot within two seconds.

- Levels: 16 bits, 256 per dB around 8000 hex. Compressor threshold is at +248. The notes' table says about 56 per dB for its message and their code says 256; the snapshot says 256.
- Frequencies: `4 x 2^(value / 4608)` Hz, so 4608 per octave. It gives exactly 100, 63, 220 and 2500 Hz for the SQ's defaults (and 10003 for 10 kHz). The notes' formula is the same curve, rounded.
- The knob layouts are `Controller.inputPages` and `mixPages`. Turning knob 1 changes page.

**High-pass slope, the rest of the gate and compressor, EQ width (v0.9).** Learned on 2026-12-13 by moving each one end to end in MixPad with `--sq-watch` running. The app then sent all 11 itself with `--sq-control-test` on ST3: each stored exactly the number sent, changed nothing else and was passed on with the same 8 bytes.

| | Message (`F7 ... <place> 00 <value>`) | In the block | Lowest to highest MixPad sent |
|---|---|---|---|
| High-pass slope | `0E 0E 0E` | +86, one byte | 1-3 = 12, 18, 24 dB/octave |
| Gate depth | `0F 0F 0F` | +100 | 0 to 60 dB |
| Gate attack | `0F 0F 10` | +92 | 10123-32633 = 50 us to 300 ms |
| Gate release | `0F 0F 11` | +94 | 23832-35747 = 10 ms to 1 s |
| Gate hold | `0F 0F 12` | +96 | 23832-39912 = 10 ms to 5 s |
| Ratio | `13 13 0F` | +267, one byte | 0-40 = 1:1 to infinity |
| Make-up | `13 13 10` | +250 | 0 to 18 dB |
| Compressor attack | `13 13 11` | +244 | 8801-32633 = 30 us to 300 ms |
| Compressor release | `13 13 12` | +246 | 27996-37541 = 50 ms to 2 s |
| EQ LM width | `11 11 12` | +134, one byte | 1-25 = 1.5 to 1/9 octave |

- The meanings of the ends are Allen & Heath's published ranges. Times follow one curve, `value = 1.1 + 5957.75 x log10(microseconds)`, which fits all eight ends to within one.
- MixPad sends the second byte twice (`13 13 0F`); the notes have 38 first (`38 13 0F`), and 08 turns up too. 38 and 08 both work on the settings above. Nobody knows what the first byte means, so the app ignores it when listening.
- Ratio steps: the values come from the notes' code, which leaves out 15, 16, 21, 23, 25, 28, 31, 34, 37 and 1-10. The app estimates those and marks them with `~`. **Compare with MixPad's screen.**
- EQ width: MixPad's screen shows 1.5 at step 1, 1 at 6, 0.5 at 16 (the default) and 1/9 at 25, and its bars follow the step. The steps between are a guess that fits the count exactly (tenths down to 1, twentieths down to 0.4, then 1/3 to 1/9), so the app marks them `~`. **Compare a few with MixPad's screen.** The notes' "Q x 8" is wrong. HM width (+140, `11 11 15`) is by analogy with LM. LF and HF have one too (below), which only matters when the band is a bell.

**To learn a new control, listen instead of guessing.** `--sq-watch <address> [minutes]` never changes the mixer. It prints every change made in MixPad or another app: the message, its values, and which bytes of the snapshot moved. Change one thing at a time in MixPad and note what its screen says. The log it saves in `~/Library/Logs` can hold channel names, so never commit it.

**Auxes, LR and FX returns** keep the same settings at the same offsets: read on the SQ-5 on 2026-12-13 with `--look` (aux 1, LR, FX return 1). Their blocks hold gate and high-pass numbers too, at the defaults, whether or not the mixer uses them. On the same day the app changed settings on Aux 8 and LR there too. Aux 1's compressor was set up as a limiter (infinity:1 at -1 dB, 30 us) for in-ears, so **never move an aux compressor without asking**. The app shows them and refuses to change them (`MixerControl.locked`, checked again in `NativeReader.set`).

**SQ graphic EQ and band shapes** (learned from MixPad on 2026-12-13, then sent by the app itself with `--sq-control-test` on Aux 8, LR and ST3 the same day: each stored exactly, changed nothing else and was put back):

- Graphic EQ: `12 12 0E <place> <band 0-27> <value>`, 256 per dB around 8000 hex, down to -12 dB, stored two bytes a band from +176 in the place's block. 28 bands, 31 Hz to 16 kHz. On or off is `12 12 0C <place> 00`, stored at +241.
- HF width `11 11 18` (+146).
- **The SQ ignores a new LF width while the band is a high-pass**: no change and nothing passed on. So the app shows `--` and sends nothing unless the shape is a bell (a shelf wasn't tried).
- Tried: the 31 Hz band (aux 8, LR) and 1 kHz (LR), the graphic EQ switch (aux 8), LM gain (LR), shapes to shelf and bell and both widths (ST3), HF width (aux 8). The other 26 bands follow the same numbering; MixPad moved 40 Hz and 16 kHz.
- LF width `11 11 0E` (+128), LF shape `11 11 0F` (+129): 0 bell, 6 shelf, 11 high-pass. HF shape `11 11 19` (+147): 0 bell, 7 shelf, 10 low-pass.

### Finding mixers on the network (UDP 51320, 2026-12-13)

An app broadcasts `SQ Find` or `CQ Find`, with no zero at the end, to UDP port 51320. Each mixer of that kind answers the sender directly, from port 51320, with its name and a zero. Both the SQ-5 and the CQ-18T answered in under 0.3 s, also with the CQ connected to an app.

- Known from three places: the CQ's answers are in our own recording of CQ MixPad, public packet captures describe the question, and both mixers answered our test.
- The SQ-5 didn't answer `SQ Find` with a zero after it. `SQMidi Find`, which Allen & Heath's MIDI app is said to use, got no answer from the SQ-5.
- The app asks every network's broadcast address three times over 1.4 s (`--find` prints who answers). A mixer on another subnet won't be found, so its address has to be typed.
- The question isn't answered with the model, only the name.

### The CQ (a CQ-18T, firmware 1.2.2, 2026-12-13)

Learned from a recording of CQ MixPad for Mac talking to it (`tcpdump`, then picked apart). The app reads names, colours, meters and the settings of inputs, outputs and LR this way, and sends the settings in the table.

- **Greeting:** `7F 00` with the UDP port for meters, `7F 01` (version), `7F 0B` with 8192 x FF, `7F 0C 02 00`, then `7F 03` for everything. The `0B` is what makes the CQ pass on changes: without it our listener got answers to requests and nothing else; with it, `F7` and `07` messages arrive at once. (The SQ's is `0A`.) A fader moved on the CQ's own screen arrives as `3F 06 0E 07 10`: the first byte differs from MixPad's (`06`), as on the SQ, so match on the second and third only.
- **One computer at a time, but an iPad can share:** the answer to `0C 02 00` is `0D 01 00`, or `0D 00 00` and a hang-up if it's taken (sometimes only a connection reset). CQ MixPad for Mac was refused while our listener was connected, and the other way round; it says "a maximum of 2 CQ Mixpad connections, or a single editor sync session". **CQ MixPad on an iPad connected and worked while our listener had that place**, and its fader move was passed on to us. What it sends after `0C` hasn't been seen. A phone wasn't tried. The app says MS-209 when it's taken and tries again every 30 seconds.
- **Keepalive:** MixPad sends `7F 05` by UDP once a second to the port the CQ gave in its `00`, and the CQ answers the same way. MixPad asks for everything (`03`) only once; asking every 2 seconds did no harm.
- Snapshot: 42824 bytes, channel blocks of 280 from 180 hex, sends of 168 from 4D9C hex (per output 6 bytes: level, pan; main at +48).
- **Values use the SQ's scales exactly**: 256 per dB around 8000 hex, 4608 per octave, the same times, ratio 0-40 and width 1-25, and the same ends. `MixerControl`'s conversions work unchanged.

| | Message (`F7 ... <place> <index> <value>`) | In the block |
|---|---|---|
| Fader | `06 06 0E`, index = output (10 hex is main) | sends |
| Mute | `06 06 0C` | +279 bit 1 |
| Pan | `06 06 10`, index = output; 0-74, 37 is centre | sends +2 |
| High-pass on, frequency | `0C 0C 0C`, `0C 0C 0D` | +103, +100 |
| Gate on, threshold, depth | `0D 0D 0C`, `0E`, `0F` | +133, +110, +112 |
| Gate attack, release, hold | `0D 0D 10`, `11`, `12` | +104, +106, +108 |
| Compressor on, threshold, ratio | `10 10 0C`, `0E`, `0F` | +226, +192, +196 |
| Make-up, attack, release | `10 10 10`, `11`, `12` | +194, +188, +190 |
| EQ on | `0F 0F 10` | +185 |
| Shape of band 1: 0 bell, 6 shelf, 11 high-pass | `0F 0F 0F`, index 0 | +141 |
| Shape of band 4: 0 bell, 7 shelf, 10 low-pass | `0F 0F 0F`, index 3 | +159 |
| **Outputs and main:** EQ on; gain, frequency, width, shape | `28 28 16`; `0C`, `0D`, `0E`, `0F` | as an input |
| Compressor switches, meaning unknown | `10 10 0D` (normally 1), `10 10 13` (normally 0) | ? |
| EQ gain, frequency, width | `0F 0F 0C`, `0D`, `0E`, index = band 0-3 | +136, +138, +140, then 6 bytes a band |

- Places (hex): inputs 00-0F, ST1 18, ST2 1A, USB 1C, Bluetooth 1E, FX returns 20-23, outputs 30-35, main 38. **Checked on the CQ-18T with `--cq-probe` on 2026-12-13:** 30 of 31 levels and mutes were the same over MIDI, and ST2 doesn't exist there. Most faders were at off or 0 dB, so the outputs and FX returns are only as sure as that. `--cq-control-test ... ip8 --look` read all 26 settings as MixPad had left them.
- Names are at +0.
- **Writing checked the same day:** `--cq-control-test` moved all 29 input settings on input 8 (high-pass, gate, compressor, 4-band EQ including on/off and LF/HF shapes), all 21 LR settings (EQ and compressor), and all 15 EQ settings on Out 1 (`aux1`, leaving its locked compressor untouched), one at a time, and put each back. Every one stored exactly where the table says, changed nothing else in the snapshot, and read the same before and after. The CQ doesn't echo a change to whoever made it. Faders, mutes and pans go over MIDI in the app, so those messages haven't been sent.
- **Learned later that day from CQ MixPad on an iPad** while `cq_watch.py` listened:
  - The EQ switch, band 1 and 4 shapes, and the `28 28` output/main EQ messages (all confirmed by writing above). The EQ of an output or main is kept in the same bytes as an input's.
  - Colour: `7F 07` with `23 23 0D 00 <place> 00 00 <colour> 00 00 00 <set> 00 00 00`, kept at +16, with `+20` = 1 when set (0 for grey/none). All seven swatches confirmed in order: `0` grey/none (`+20 = 0`), `1` red, `2` orange, `3` yellow, `4` green, `5` blue, `6` purple. On the Extender (which has no orange), `2` maps to yellow and `6` to magenta.
  - Solo (Listen): `F7 17 17 0C <place> 00 00 00` from MixPad (`F7 3F 17 0C <place> 00 00 00` from the CQ's own screen) is a **toggle** (identical bytes for on and off). The live solo state is broadcast ~25 times a second in **UDP packet `0A`** (92 bytes): a bitmask starting at body byte 4 (`byte[4 + place / 8]`, bit `place % 8`). Confirmed on three channels: input 8 (`07`, byte 4 = `80`), Bluetooth (`1E`, byte 7 = `40`), and Out 1 (`30`, byte 10 = `01`). **Checked on a real CQ-18T on 2026-12-13** with `--cq-solo-test` on input 8: Listen lit on the mixer/MixPad and UDP `0A` reported on and off cleanly.
  - The CQ-18T has **no graphic EQ** (4-band PEQ and Feedback Assistant only).
- Seen on the CQ's own screen: fader, mute and pan start with `3F`. Preamp gain is `40 0A 0C <input> 01`, 256 per dB around 8000 hex, kept at byte 31248 for input 1, then 4 bytes an input. `49 31 0C 00 00` came twice, meaning unknown.
- Not known yet: how the two unknown compressor switches (`10 10 0D`, `10 10 13`) are kept; USB meters (inferred at threes 18-19 between ST and Bluetooth).
- **Meters:** UDP kinds 08 (320 values), 09 (404), 17 (380), 18 (32), 25 a second each, in the SQ's units (and 0A, 92 bytes, is the solo bitmask above). A unity (0 dBFS) 1 kHz sine tone over Bluetooth read `+18.0 dB` (`0x9200`), confirming 0 dB = -18 dBFS just like the SQ:
  - **17** (used for inputs, outputs and LR): threes, level first, the third looks like gain reduction. Confirmed with real signals on input 1 (`0`), ST L/R (`48, 51`, threes 16-17), Bluetooth L/R (`60, 63`, threes 20-21), Outputs 1-6 (`96, 99, 102, 105, 108, 111`, threes 32-37; Out 1 read post-compressor), and LR L/R (`114, 117`, threes 38-39). USB L/R (`54, 57`, threes 18-19) sits between ST and Bluetooth.
  - **09** (used for FX returns): the four FX units sit from index 296 in blocks of 8 values — `0-1` input L/R and `2-3` **FX return L/R** (`298/299`, `306/307`, `314/315`, `322/323`, confirmed for FX 1-4 including the reverb decay tail on FX 1). Outputs 1-6 and LR also appear in `09[0..63]` (8 values per bus).
  - **08**: ten values a channel, the same order. Value 3 went from -20 to 0 when the microphone opened, so probably the gate.
  - **18**: 0 followed LR. Not worked out further.
- **Positions checked 2026-12-13:** after the MixPad moves, channel 8's block held exactly the last value sent for each of them (16 of 16), and nothing outside channel 8 had changed. Compressor on (+226) is by elimination: the only other byte that went from 0 to 1. EQ was checked on band 1 (from 0) only; the other bands' places come from their default frequencies.
- `python3 -I tools/cq_watch.py <address>` listens like `--sq-watch` does, and waits if another app has the CQ. Its logs, and any recording, hold channel names and settings: never commit one.

Still to do on an SQ-Rack: the same probe (PA down, MixingSurface quit).

`MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe <address> [MIDI channel]`

- MS-208 means its snapshot is a different size, so the positions have to be worked out again from the saved file.
- The saved file (`~/Library/Logs/MixingSurface-probe-….txt`, one line per message: seconds, tcp kind or udp, hex) holds channel names: never commit one.

## Violet Audio dMix 128

Verified read-only on Firmware `3.0.6` (on a real dMix 128 via `--dmix-probe`, 2026-12-31) plus Violet Audio's official VSKP Protocol Reference, Control Integration Specification, Integrator Manual, and web GUI (`app.js`).

### VSKP (TCP port `1703`)

Plain UTF-8 newline-delimited text (`\n`, `\r` stripped), no handshake or authentication.

- **Commands:** `?key` query, `??key` JSON spec, `key=value` set (`%key=0..1` normalized), `+pattern` subscribe (sends current values immediately and pushes changes), `-pattern` unsubscribe, `noop`, `quit`. Lines starting with `#` are comments/errors (`#error`, `#clamped`, `#done`).
- **Wildcards:** `*` matches one dot-separated component, `**` matches recursively.
- **Counts (0-based indices):** `i.0..i.127` (128 inputs), `a.0..a.31` (32 auxes), `s.0..s.11` (12 subgroups), `r.0..r.11` (12 FX returns), `f.0..f.11` (12 FX sends), `x.0..x.15` (16 matrices), `v.0..v.23` (24 VCAs), `m` (master LR, no index).
- **Fader curve (`DMixFader`):** exact polynomial+sine taper from `app.js`, verified live (`m.mix=0` ↔ `%m.mix=0.7647058824`, range `-200..10` dB). MixingSurface maps 14-bit raw values linearly onto normalized `0..1` so 0 dB sits at ~76.5% of the X-Touch Extender's travel.
- **Core keys:** `<p>.mix` (`-200..10` dB), `<p>.mute` (`0`/`1`), `<p>.pan` (`0..1`, `0.5` centre), `<p>.solo` (`0`/`1`), `<p>.name` (string, `<NL>` escaped), `<p>.color` (`0..11`, mapped to X-Touch `0..7`), `<p>.linkedLR` (`0`=none, `1`=left, `2`=right), `<p>.aux.<k>.value` / `.pan`, `<p>.fx.<k>.value`, `show`, `snapshot`.
- **Processing (`DMixMap`):**
  - **Bypass switches are inverted** (`1`=ON in `MixerControl` ↔ `0` in VSKP): `.eq.hp.bypass`, `.gate.bypass`, `.comp.bypass`, `.eq.bypass`, `.geq.bypass`.
  - **HPF:** `.eq.hp.freq` (Hz), `.eq.hp.slope` (`12`/`18`/`24` dB/oct).
  - **Gate (inputs):** `.gate.thresh` (`-80..0` dB), `.gate.depth` (**negated**, `-100..0` dB), `.gate.attack` (`0.5..500` ms), `.gate.hold` (`0..500` ms), `.gate.release` (`10..2000` ms).
  - **Comp (auxes stay locked):** `.comp.thresh`, `.comp.ratio` (`1..20`), `.comp.attack`, `.comp.release`, `.comp.gain` (`0..24` dB).
  - **4-band EQ (`b1..b4`):** `.gain` (`-15..15` dB), `.freq` (`20..20000` Hz), `.q` (`0.1..15`, converted via octave bandwidth `Q = sqrt(2^bw)/(2^bw - 1)`), `.type` (`bell`/`lshelf`/`hpf` and `bell`/`hshelf`/`lpf`).
  - **GEQ (auxes, LR, subgroups, matrices):** 31-band `.geq.peak.0..30`; `MixerControl` 28-band `31..16k` maps to index `+2` (`peak.2..peak.29`).

### Live VU Meters & Select Sync (Socket.IO v4 / WebSocket, TCP port `80`)

- Direct RFC 6455 upgrade to `/socket.io/?EIO=4&transport=websocket` (never sends `INIT`, avoiding the multi-megabyte snapshot).
- On Engine.IO `0{...}` replies `40`; replies `3` to ping `2`.
- Parses `42["message",{"cmd":"VU","id":0,"data":{...}}]` where Base64 byte `b` converts to MCU meter dB (`0 dB = -18 dBFS`): `b == 0 ? -200 : (b * 0.004167508166392142 - 1.0) * 80.0 + 18.0`.
  - Mono arrays (`1 byte/ch`): `in.pre` (128), `aux.pre` (32), `mtx.pre` (16).
  - Stereo arrays (`2 bytes/ch`, louder side): `sub.pre` (24), `fx.pre` (24), `fxr.pre` (24), `m.pre` (2).
- Selection sync sends and receives `42["message",{"cmd":"SELECT_CHANNEL","args":{"channel":"<prefix>"}}]` (and accepts `SYNC_ID` `strip`).

### mDNS Discovery (`MixerFinder`)

Sends a standard DNS PTR query for `_nmos-node._tcp.local.` (`QU=1` unicast reply) to `224.0.0.251:5353` from an ephemeral UDP socket (never binding port `5353`) and recognizes instances whose name contains `dmix`.
