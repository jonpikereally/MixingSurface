# MixingSurface

A Mac menu bar app that turns a Behringer X-Touch Extender into a fader surface for an Allen & Heath **SQ** (SQ-5, SQ-6, SQ-7, SQ-Rack) or **CQ** (CQ-12T, CQ-18T, CQ-20B).

Extender ⇄ USB or network ⇄ Mac ⇄ network ⇄ mixer

Needs an Apple silicon Mac with macOS 13 or later, and a mixer on SQ firmware 1.5.0 or CQ firmware 1.2.0, or later.

> **Early version.** It passes its tests against pretend mixers and has been tried with a real SQ-5 and CQ-18T, and since v0.14 with a real Extender. Not every control has been checked on it yet, so don't rely on it for a show.

## Set up

1. **Extender (optional):** hold SELECT on channel 1 while switching it on. Set it to **MC** mode and the **USB** interface, then connect it to the Mac by USB. Or connect it by Ethernet (below). Without an Extender, choose **Virtual Extender Surface** (`⌘1`) from the menu bar (or Dock / Window menu) to open an on-screen 8-strip virtual Extender that runs through the same controls, meters and safety rules. You can choose whether the app lives in the **Menu Bar Only**, **Dock Only**, or **Dock and Menu Bar** in Settings (or under **Show App In**). Turn on **Open Virtual Extender Surface Automatically** to have it open whenever the app starts. Both are in the menu bar item's menu, and in the **Settings** menu when the app is in the Dock.
2. **Network:** put the Mac on the same network as the mixer. Use a cable if you can. If you turn DHCP off on the mixer, give it a fixed address in the Mac's range with the same subnet mask, outside the range the router hands out; otherwise the app shows MS-211 with the Mac's range. With no router, give the Mac a fixed address in the mixer's range instead.
3. **App:** open the app's menu bar item (it says SQ or CQ). Choose your kind of mixer under **Format** (SQ, SQ-Rack or CQ), then your mixer under **Mixer**: opening that searches the network and lists the mixers by name. If yours isn't there, choose **Enter Address…** and type its IP address. Settings… has the same choices.
4. **SQ only:** set the MIDI channel to match the mixer's, under Utility → General → MIDI. A CQ always uses channel 1.

The app controls one mixer at a time. Switch under Format in the menu; SQ and CQ each keep their own address, layers and names. SQ-Rack shares the SQ's: it's the same mixer, and only changes how SELECT works (below).

If macOS asks about the local network, allow it.

### The Extender over the network

Instead of USB, the Extender can be anywhere on the Mac's network, by cable from its REMOTE port. The app connects to it directly, so you don't need to set anything up in Audio MIDI Setup.

1. Hold SELECT on channel 1 while switching the Extender on. Knob 1: **MC**. Knob 2: **Network**. With knob 3 on **Mode**, turn knob 4 to **SLAVE**. With knob 3 on **DHCP**, turn knob 4 to **ON**. Press SELECT 1 to save.
2. Wait until the address on its displays stops changing.
3. In Settings…, under **Extender**, set Location to **Network** and type that address.

If it's switched off or unplugged, the app notices within about 5 seconds, and connects again and redraws everything when it's back. If the Extender is already connected to a session in macOS's MIDI Network Setup, disconnect it there first.

A router can give the Extender another address later. If it stops connecting, compare the address on its displays with the one in Settings, or give it a fixed one in your router.

## What the controls do

| Control | Does |
|---|---|
| Fader | The strip's level, or its send when a bus is picked or a channel is spilled. The motors follow the mixer. |
| MUTE | Mutes the channel. Does nothing while a channel's sends are spilled. |
| Knob | Turn: pan or balance. Press: centres it. Hold for half a second: opens that input, aux (output on a CQ) or LR (below). |
| REC 1–8 | Picks the layer (the lit button is the current one). With **Use SQ Layers**, REC 1–6 are the SQ's layers A–F, and REC 7 and 8 go back and on along one; both together ask to steal them |
| SELECT 1–8 (SQ) | Press: selects the strip's channel on the mixer, as its Sel key would. The SQ can only select a channel on the layer it's showing, so for one that isn't, the display says so. With Format set to SQ-Rack, which has no faders to move, the app moves the rack to the channel's layer first, so any channel can be selected. Hold for half a second: puts the strip's sends bus on the faders, with its master on the LR strip; hold again for the main mix. The selected channel's button stays lit, also when it's picked on the mixer; the bus's button blinks. |
| SELECT 1–8 (CQ) | Press: puts the strip's sends bus on the faders, and its master on the LR strip. Press again for the main mix. |
| SOLO 1–8 | Solos (PAFL / Listen) the strip's channel; press again to stop. Or presses the mixer's SoftKeys if you turn that on in Settings (1–8 on an SQ, 1–3 on a CQ). |
| Display | Name on top, level in dB below. Messages run along the lower lines, a word or two on each display |

Each of the 8 layers has 8 strips: any input, group, FX return, LR, aux, FX send, matrix or DCA on an SQ; any input, ST, USB, BT, FX, output or DCA on a CQ. By default, **Always keep Master LR on strip 8 (banks of 7)** is on in Settings, locking fader 8 to Master LR across every layer (`Ip 1–7`, `Ip 8–14`, …); turn it off for 8-channel banks (`Ip 1–8`, `Ip 9–16`, …) with all 8 strips free.

**Use SQ Layers** (SQ only, as in SQ MixPad): the strips come from the SQ's own layers, set on it under Setup → Strip Assign, instead of the app's. Each layer is shown 7 strips at a time (8 when strip 8 isn't kept for LR): REC 1–6 pick layers A–F, the lit one is the layer you're on, and REC 7 and 8 light when there's more of it back or on. Pressing a layer key on an SQ-5, 6 or 7 moves the Extender to that layer too; the Extender never changes the SQ's own layer. Names, colours and sends buses still come from the app. Turn it on in Settings, next to Always keep Master LR, or under Layer in the menu, which then lists layers A–F and, below them, the parts of the one you're on by the SQ's own fader numbers (Faders 1-7, 8-14, 15-16 on an SQ-5). Until the SQ has sent its layers, the app's own are used.

**Steal SQ Layers** copies the SQ's layers into the app's own 8 and turns Use SQ Layers off, so each is one REC press instead of pages. With Use SQ Layers on, press REC 7 and 8 together: the displays ask, then SELECT 7 is yes and SELECT 8 is no. (Any REC button, or 10 seconds, is no too.) It's also in the **Layer** menu and in Settings, and works there with Use SQ Layers on or off. It replaces all 8 of the app's layers, so save a configuration first if you want them back; nothing changes on the SQ. Gaps are closed, and each SQ layer starts a new one here. If that needs more than 8, a channel that's on several is copied once, then the SQ's layers run on into each other and the end is left out. It tells you how many before you say yes: an SQ's standard layers hold more than fits, so take what you don't need off them first.

To change the app's own layers, choose **Edit Layers…** under Layer in the menu. **Edit Faders Control…**, under Faders Control, is where you pick each strip's sends bus.

**If a fader moves but springs back without changing the mixer,** the Extender isn't sensing your finger on it. Turn off **Require touch to move faders** in Settings (or on the Raspberry Pi's page). From v0.23 this also tells the Extender to send moves it feels no finger on, which a real one needed. Every fader then changes its level whenever it moves, so a bump does too. Moves are still ignored for a moment after the app has moved that fader itself, such as on a new layer. Try it with the PA down first.

**Buttons and Knobs** (in Settings, and on the Raspberry Pi's page) change what pressing and holding SELECT, a knob and REC do; the table above is the standard. Each can select the channel, put the strip's sends bus on the faders, spill the channel's sends, centre the pan, open the channel's settings, pick the layer, or nothing. When holding a button does something, its press happens as you let go; otherwise straight away. MUTE, SOLO, the faders and turning a knob don't change. The menu's Layer and Faders Control say which button does them now.

**Spilling a channel's sends** puts its send to each strip's sends bus on the faders: strip 3 is its send to strip 3's bus, named and metered as that bus, with SOLO listening to it. The knob pans the send to a stereo aux. MUTE does nothing then, so nobody's mix is cut by accident. Spill again, pick a layer or choose Main Mix to go back. On an SQ it selects the channel too. It's also under Faders Control in the menu, for the channel selected on the SQ.

**Stereo pairs on an SQ** take one strip. Its fader and MUTE work both sides and its knob is the balance. When you link or unlink inputs on the mixer, the input layers are dealt out again within a second or so, as long as you haven't picked their strips yourself. A strip you gave the right-hand input of a pair controls the pair.

**MixPad can follow SELECT.** In SQ MixPad, turn on **Follow SQ Channel Select** (Setup > MixPad).

## Configurations

Save everything that's set under a name, such as the venue or the band, and go back to it later: **Configurations** in the menu, or the button at the bottom of Settings.

- **Save Configuration…** keeps the mixer, its address and options, and the layers, names and colours for both SQ and CQ. It never includes levels or anything else that's on the mixer.
- **Choosing one loads it.** Nothing on the mixer changes. If it's for the same mixer, the faders carry on without reconnecting; if it's for another one, the app asks first while a mixer is connected.
- **Anything you hadn't saved is kept** as "Before last load", so you can go back.
- Each one is a file. **Show in Finder** is where to copy, rename or delete them, and **Load from File…** takes one from another Mac.

Where the app shows, the Extender's port and the update source belong to your Mac, so they aren't in it.

## Opening one channel (inputs, auxes or outputs, and LR)

Hold a strip's knob for half a second. All eight knobs then belong to that channel. For an input:

| Knob | Turn | Press |
|---|---|---|
| 1 | Next or previous page | Go back |
| 2 | High-pass frequency | High-pass on or off |
| 3 | Gate threshold | Gate on or off |
| 4 | Compressor threshold | Compressor on or off |
| 5-8 | EQ band (LF, LM, HM, HF): gain | Frequency, then width, then shape (LF and HF only), then gain again. Hold for the whole EQ on or off. |

Page 2 is the high-pass and gate, page 3 the compressor. Display 1 shows which page you're on and how many there are (`Pg 2/3`), and that channel's SELECT flashes. The display of a knob on an EQ band takes that band's colour from MixPad: LF magenta, LM cyan, HM blue and HF red. On an SQ, opening a channel also selects it on the mixer (when it's on the layer the SQ is showing), and pressing another strip's SELECT moves the knobs to that channel.

**Channel Pages** (in Settings, and on the Raspberry Pi's page) changes what's on those pages: one set for inputs, another for auxes and LR, up to 10 pages each. Choose what knobs 2 to 8 do on each page, name it, and add or remove pages. An EQ band can be one knob that steps through its settings, or a knob for each. Knob 1 always turns the pages and goes back. A page with nothing on it is skipped, and **Standard** puts back the ones described here.

| Knob | Page 2 | Page 3 |
|---|---|---|
| 2 | High-pass frequency, press for on or off | Compressor threshold, press for on or off |
| 3 | High-pass slope | Ratio |
| 4 | Gate threshold, press for on or off | Attack |
| 5 | Gate depth | Release |
| 6 | Gate attack | Make-up gain |
| 7 | Gate hold | |
| 8 | Gate release | |

An aux or LR has no high-pass or gate, and has a graphic EQ instead. With sends on the faders, the LR strip is the aux's own master, so its knob opens that aux.

| Page | Knobs 2-8 |
|---|---|
| 1 | Knob 2 switches the graphic EQ on or off. Knob 4 is the compressor and 5-8 the EQ bands, as on an input. |
| 2 | The compressor, as on an input's page 3 |
| 3-6 | The graphic EQ, seven bands a page from 31 Hz to 16 kHz, 1 dB a click |

**An aux's compressor is shown but locked**, because it's often the limiter protecting someone's ears. Change it on the mixer or in MixPad. Pressing a graphic EQ knob does nothing, so you can't undo a feedback cut by accident.

A lit ring means on and shows where it's set; `--` means off. Faders, MUTE and SOLO keep working on the strips they were on, and a touched fader shows its level. Pan is off until you go back. Changing layer or bus goes back too. EQ width is in octaves, so a smaller number is narrower; on LF and HF only a bell has one, so it shows `--` for the other shapes. A ratio or width with `~` in front is an estimate.

**On a CQ** inputs 1-16, the outputs and LR can be opened. The knobs are the same, except that there's no high-pass slope and no graphic EQ, so an output or LR has two pages. An output's compressor is locked, like an aux's on an SQ. The Extender has to be plugged in, and "Use the CQ's names, meters, solo and channel settings" on in Settings. A CQ has room for one computer this way: meanwhile CQ MixPad can't connect from a computer, but on an iPad it can.

## Safety

- The mixer is always right. Connecting, changing layer or picking a bus never sends a level.
- A fader sends only while a finger is on it, and only after the mixer has said where that level is. (With Require touch to move faders off, it sends whenever it moves.)
- If a strip changes job under your finger, lift it before it controls the new channel.
- **Show Lock** (menu, Settings, Live Monitor, and the top of the Raspberry Pi's page): locks mixer, connection, layout, configuration load/delete, Pause Mixer Link and hardware REC 7+8 Steal SQ Layers during a show. Live mixing, Reconnect, Resend, Resume Mixer Link and Live Monitor keep working.
- **Pause Mixer Link** (menu, Live Monitor, and the Raspberry Pi's page): disconnects from the mixer without quitting so another app (such as Allen & Heath MIDI Control or `--sq-probe`) can use the mixer's single MIDI connection. Resumes automatically on Reconnect or restart.
- **Live Monitor** (`⌘2`, menu, Virtual Extender Surface, and the Raspberry Pi's page): shows decoded MIDI, Extender and native mixer events in real time, with Simple/Advanced filtering (hiding periodic polling and display redraws by default), source/direction/text filters, pause, copy, and raw hex bytes on click. Untouched fader moves are flagged in Simple view so dead touch sensors show up immediately.

## Limits

Most of these are things the mixers' MIDI protocols don't include:

- no meters for an SQ's groups and matrices, or DCAs
- no solo for DCAs
- on an SQ, a solo that was already on when the app connected doesn't light its SOLO button; the first press lights it and the next switches it off (a CQ reports active solos continuously)

A CQ accepts only one network MIDI connection at a time, so close Allen & Heath's MIDI Control app or anything else using it. On a CQ, pan to a pair of outputs works when they're linked and Follow Main LR Pan is off.

## What uses the mixer's own protocol

The displays show the mixer's own names and colours (and, with Use SQ Layers, its layers), and the Extender's meters show the level of inputs, auxes, FX returns and LR, before the fader. The clip light comes on at the same level as the SQ's own Pk light. What you set in Settings wins, and you can turn each of these off there. It uses the SQ's undocumented control protocol, the one SQ MixPad uses. Solo and the settings above are all the app changes over it; the rest is reading. While the Extender is plugged in it keeps one of the mixer's app connections open; otherwise it connects for a moment and leaves. Reading, and those messages on an input, aux or LR, are checked on an SQ-5. On an SQ-Rack, selecting and changing its layer are checked; the rest should be the same.

On a CQ the same goes for its names, colours (orange maps to yellow), meters, solo (Listen) and channel settings. Reading all of them and changing solo and channel settings on an input, output or LR are checked on a CQ-18T.

Quitting the app or unplugging the Extender leaves solos as they are.

To check your own mixer, with MixingSurface quit:

```
MixingSurface.app/Contents/MacOS/MixingSurface --sq-probe 192.168.1.60
```

Use your mixer's address, and `--cq-probe` for a CQ. It changes nothing on the mixer. It finds the MIDI channel, lists the names, colours and loudest levels, compares levels and mutes with the documented MIDI protocol, and saves what the mixer sent to `~/Library/Logs`. That file includes your channel names and the mixer's user profiles, so don't share it.

The message format comes from the notes in [allen-heath-sq-tools](https://github.com/hrueger/allen-heath-sq-tools) (MIT).

## Test and build

```
./test.sh
./build.sh
```

`Tests/fake_mixer.py` is a pretend SQ, or a CQ with `--cq`. Run it, set the address to 127.0.0.1, and you can try an Extender with no mixer.

## Raspberry Pi (early)

`Sources/Pi` is the same mixer logic for a Raspberry Pi with no screen, so the Extender can work without a computer, with a settings page you open from a phone at `http://mixingsurface.local`. It runs on a Raspberry Pi 4 (Raspberry Pi OS Lite, 64-bit) with a real SQ-Rack and Extender, by cable or Wi-Fi. There's no ready-made download yet: you build it on a Mac with `build-pi.sh`, then copy the program and the `pi` folder's files to the Raspberry Pi, where:

- `sudo bash install.sh` installs or updates it. It starts with the Raspberry Pi.
- `sudo bash add-wifi.sh "Network name"` saves another Wi-Fi network, such as the one you use at gigs. It asks for the password.
- `sudo bash readonly.sh prepare`, then `sudo bash readonly.sh on`, makes the Raspberry Pi safe to unplug without shutting it down. The memory card is locked, except for the moment a changed setting is saved, so wait about 5 seconds after a change. `sudo bash readonly.sh off` undoes it.

After a power cut the mixer lets the Raspberry Pi back in as soon as it has started. If a write-protected Raspberry Pi ever doesn't start, put its card in a computer, open `cmdline.txt` and take out `overlayroot=tmpfs` at the beginning.

Errors are listed in [ERRORS.md](ERRORS.md). Not affiliated with Allen & Heath or Behringer.
