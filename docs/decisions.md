# Decisions and findings

Why AudioMaster works the way it does, and what was learned from the real equipment. Read this before changing how the app talks to a device.

The findings come from one home setup in December 2026: a Denon AVR-X2700H, an Audioflow 3S-4Z and a WiiM Pro Plus on firmware 4.8.833841. Other models or firmware may behave differently.

- [Overall design](#overall-design)
- [Amplifier](#amplifier)
- [Speaker switch](#speaker-switch)
- [WiiM](#wiim)
- [Playing a searched song](#playing-a-searched-song)
- [Screens](#screens)
- [What hasn't been tested](#what-hasnt-been-tested)

## Overall design

**Native app, straight to the devices.** All three devices accept commands over the local network, so there is no server to run or account to create.

**Device code is separate from the screens.** `Kit` can be tested on a Mac without a phone or simulator.

**Pretend devices for testing.** Real tests make noise and change what people are listening to. `Tools/fake_devices.py` lets the whole app be tested without that. Tests on real equipment are off by default.

**Built-in addresses.** The author's devices have fixed addresses, so the app starts with those. Find devices is there for when one changes.

**Read back after a change.** Devices sometimes accept a command and ignore it. After most changes the app reads the state again instead of assuming it worked.

## Amplifier

**Each zone is switched separately.** The Denon also has a command that switches the whole amplifier. The app never sends it, because it would affect a zone someone else is using.

**Each zone has its own power switch.** Earlier versions had All On and All Off buttons, which only switched Zone 2 because Zone 1 is the TV. A switch on each zone replaced them.

**Starting music turns on Zone 2 and sets it to CBL/SAT**, the WiiM's input. Play, presets and searched songs all do this, so the music can be heard. There are limits:

- If Zone 2 is already on, nothing about it changes, because someone may be listening to another source.
- If Zone 1 is already playing the WiiM, Zone 2 stays off.
- Zone 1 is never turned on this way.
- If Zone 2 was set to follow Zone 1, it changes to CBL/SAT. Changing the TV's source then doesn't cut off the music.

**There is a fixed list of allowed commands.** The final text of every command is checked just before it is sent (`DenonAllowlist`), so a bug elsewhere can't send something unexpected.

**Volume has a maximum for each zone.** The defaults are 70 for Zone 1 and 60 for Zone 2. Turning Zone 2 on also lowers it if it was left louder.

**One connection stays open.** The amplifier accepts very few at once. The app closes its connection in the background so other apps can connect.

### What the amplifier did

| Finding | What the app does |
| --- | --- |
| It ignores some commands for a few seconds after waking. | Checks source changes and Zone 2's volume limit, and tries again if needed. |
| Denon asks for a one-second gap after a power command. | Waits before sending the next command. |
| Zone 2 ignored TV Audio in both attempts. | Doesn't offer it for Zone 2. |
| Zone 2 ignored Blu-ray and Game in the one attempt made. | Still offers them, and says so if the change fails. |
| During a test that switched Zone 2 to NET and then to Source, Zone 1 turned on and changed to NET. The cause was never proven. | Doesn't offer NET for Zone 2. |

## Speaker switch

- The Audioflow **lists** its outputs from 0, but **commands** count from 1. `AudioflowClient` converts between them.
- All four outputs can be set at once by sending four digits, such as `1 0 0 1`.
- Buttons appear in the order A, B, D, C to match the author's rooms. Only the position changes, not the output each button controls.

## WiiM

**Its certificate is self-signed.** The app accepts it only for addresses on the home network.

**Shuffle and repeat share one setting.** `PlayMode` converts it. The app reads it back, because some music apps keep control of it themselves.

| Code | Meaning |
| --- | --- |
| 0 | Repeat all |
| 1 | Repeat one |
| 2 | Shuffle and repeat all |
| 3 | Shuffle |
| 4 | Both off |
| 5 | Shuffle and repeat one (reported by the WiiM, but not settable) |

**WiiM Home can be opened, but not on a song.** The link `wiimhome://` opens the app. No link to a song or search was found, so without a Google key the app copies the words for pasting.

## Playing a searched song

This took the most experimenting. The WiiM has an undocumented queue service (`PlayQueue`, UPnP, port 49152). It accepts a list of tracks or a `SearchUrl`, which is a YouTube Music address the WiiM loads itself using its own sign-in.

| Tried | Result |
| --- | --- |
| The WiiM's own search command, `SearchQueueOnline` | Error 501, not available |
| A queue holding one or two tracks, with no `SearchUrl` | Accepted, but nothing played |
| `SearchUrl` for a mix based on the song (`RD…` or `RDAMVM…`) | Played similar songs, but not the chosen one |
| The chosen track plus a mix `SearchUrl` | The mix replaced the chosen track |
| Adding the track to the current queue, `AppendTracksInQueueEx` | Replied OK, but nothing was added |
| `SearchUrl` for an album's playlist | Played the album |
| **`SearchUrl` for a temporary playlist holding only that song** | **Played the chosen song** |

**A reply of OK doesn't mean it worked.** Several failed attempts replied OK, so the app checks that the song is in the queue and playing.

**Where the temporary playlist comes from.** Opening `youtube.com/watch_videos?video_ids=…` redirects to an address containing a new playlist ID. YouTube's phone site skips this step, so the app identifies itself as a desktop browser. This isn't an official feature and could stop working.

**The mix turned out to be useful.** It became the "play songs like this" button.

**The WiiM's own sign-in is left alone.** The app never reads the YouTube Music login stored on the WiiM. Song lookup uses the owner's Google key through Google's official search instead.

**Search doesn't play the first match.** An early version did. Listing the matches first avoids playing the wrong version and leaves the current music alone.

## Screens

- **Music has its own tab**, which keeps the zone controls on one screen.
- **Zone cards are compact**, with the source beside the name, so everything fits without scrolling.
- **The app opens on Music**, including when you come back to it, because starting music is the usual first step.
- **Matches close on an outside tap**, and that tap still works the button underneath.
- **The seek bar sends one command on release**, not a stream of them while dragging.

## What hasn't been tested

An early test on real equipment covered Zone 2 power, volume and source, all four speakers, and WiiM play and pause. The one-song playlist method was also tested on the real WiiM.

These have automated tests only against pretend devices:

- Zone 1 controls
- presets, shuffle and repeat
- seeking
- Play turning on Zone 2 and setting its source

Voice search can't be tested in the simulator, so it needs checking on an iPhone.

## Ideas not built

- Volume controls on the Music tab
- Keeping the Google key in the iPhone's Keychain
