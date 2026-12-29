# Decisions and findings

Why AudioMaster works the way it does, and what was learned from the real equipment. Read this before changing how the app talks to a device.

The findings come from one home setup in December 2026: a Denon AVR-X2700H, an Audioflow 3S-4Z a WiiM Pro Plus on firmware 4.8.833841, and an SVS SB-2000 Pro. Other models or firmware may behave differently.

- [Overall design](#overall-design)
- [Amplifier](#amplifier)
- [Rooms](#rooms)
- [Speaker switch](#speaker-switch)
- [WiiM](#wiim)
- [Playing a searched song](#playing-a-searched-song)
- [Subwoofer](#subwoofer)
- [Screens](#screens)
- [What hasn't been tested](#what-hasnt-been-tested)

## Overall design

**Native app, straight to the devices.** The amplifier, speaker switch and WiiM accept commands over the local network, and the subwoofer over Bluetooth, so there is no server to run or account to create.

**Device code is separate from the screens.** `Kit` can be tested on a Mac without a phone or simulator.

**Pretend devices for testing.** Real tests make noise and change what people are listening to. `Tools/fake_devices.py` lets the whole app be tested without that. Tests on real equipment are off by default.

**Built-in addresses.** The author's devices have fixed addresses, so the app starts with those. Find devices is there for when one changes.

**Read back after a change.** Devices sometimes accept a command and ignore it. After most changes the app reads the state again instead of assuming it worked.

## Amplifier

**Each zone is switched separately.** The Denon also has a command that switches the whole amplifier. The app never sends it, because it would affect a zone someone else is using.

**Starting music turns on the rooms used last and sets Zone 2 to CBL/SAT**, the WiiM's input. Play, presets and searched songs all do this, so the music can be heard. There are limits:

- If any room is already on, nothing changes, because someone may be listening to another source.
- If Zone 1 is already playing the WiiM, the rooms stay off.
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

## Rooms

**The app treats the system as five places: the TV and four rooms.** Earlier versions had a card for each amp zone and separate speaker buttons, so hearing one room took two steps. Now there is one card with five switches. A room is on only when its speaker output and Zone 2 are both on, and the app works out both.

**The order of steps matters.**

- First room on: the speaker outputs are set before Zone 2 turns on. If the speaker switch fails, Zone 2 stays off, so nothing starts in the wrong room.
- Last room off: Zone 2 turns off before the output does.
- Zone 2 already on with no rooms: the volume and source are put right before a room is opened.

**Each change starts by asking the devices for their state**, because the screen can be a few seconds old. Quick taps wait in line and are done in order.

**Rooms turned off within a minute of each other are remembered together.** Otherwise Play would bring back only the last one you turned off.

**One volume covers both amp zones when they play the same source.** On different sources, people are listening to different things, so the volume controls only the zone with the WiiM, or the rooms if neither has it. A zone that joins the same source takes the volume and mute of the one already playing. The shared limit is the lower of the two maximums. If the zones were set apart, the shared control starts from the quieter one, so nothing jumps up.

**Sources are chosen only on the Details tab.** Play sets the rooms to the WiiM and the TV joins them with a tap, so the main card rarely needs a source. A picker there was removed because it named the TV's source even when only rooms were selected.

**The last place off pauses the music**, because nobody can hear it.

**The Details tab skips all of this.** It shows what each device reports and changes one thing at a time.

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

## Subwoofer

**It's controlled over Bluetooth.** SVS doesn't publish how. The messages come from [pySVS](https://github.com/logon84/pySVS), which was written for the SB-1000 Pro. Reading an SB-2000 Pro showed the same layout.

**The app connects only while Zones or Details is open**, because the subwoofer accepts one connection at a time and the SVS app needs it too. Zones is included so its status mark is real. Its Bluetooth can also turn off while it sleeps.

**It isn't checked every few seconds.** Others report that each check lights its front panel. It reports some changes by itself.

**An empty preset is never loaded.** [Another owner found](https://github.com/dangerouslaser/svs-subwoofer-ha/issues/36) that this wiped the settings and put the volume almost at its maximum.

**The active preset is worked out, not reported.** The app compares the current sound with each preset and ignores the volume, because turning the volume up or down doesn't make it a different preset. The factory settings can't be read, so they're recognised only after they've been loaded once from the app.

**Saving changes only a preset's volume.** The subwoofer's save command stores all of its current settings. The app allows it only when the rest already matches that preset, so it can't copy one preset's EQ into another.

**The SVS app can't be opened directly.** Version 1.3.106 registers no link of its own. It lists `svsound.com` links, but SVS's website doesn't have them set up. WiiM Home can be opened because it registers `wiimhome://`.

**Loading a preset also loads its volume**, because that's how the subwoofer does it.

An SB-2000 Pro whose presets had never been saved over held presets named MOVIE, MUSIC and CUSTOM, all at -10 dB. MOVIE and CUSTOM were identical, and MUSIC had two EQ bands on.

## Screens

- **Music has its own tab**, which keeps the zone controls on one screen.
- **The TV button is orange only when it plays the WiiM.** On any other source it stays grey but says it's on, because orange means the music is playing there. Tapping it while rooms are playing makes the TV join them. It used to turn the TV off, which was a surprise. Tapping again restores its earlier source, volume and power, so joining the music never loses the TV's settings. If the TV was switched off or changed outside the app in between, nothing is restored.
- **The volume buttons are read indirectly.** iOS has no official way for a remote app to use them. The app watches the phone's own volume, treats a small change as a press, then puts it back using a hidden system volume control (`VolumeButtons`). It can't work from the lock screen or in the background, and an iOS update could break it. It pauses during voice search, which needs the phone's audio.
- **The Zones tab is one card**, so there is nothing to reorder and no need to know which amp zone a room is on.
- **The Details cards can be reordered** by holding one, because which card matters most is a personal choice. Holding opens a list instead of dragging the cards themselves, because the cards are tall and full of controls.
- **The app opens on Music**, including when you come back to it, because starting music is the usual first step.
- **Matches close on an outside tap**, and that tap still works the button underneath.
- **The seek bar sends one command on release**, not a stream of them while dragging.

## What hasn't been tested

An early test on real equipment covered Zone 2 power, volume and source, all four speakers, and WiiM play and pause. The one-song playlist method was also tested on the real WiiM.

The author has since used the TV button and the iPhone's volume buttons with the real equipment, and both worked.

These have automated tests only against pretend devices:

- Zone 1's controls on the Details tab
- presets, shuffle and repeat
- seeking
- Play turning rooms on and setting their source
- pausing the music with the last switch off
- the amplifier and speaker controls on the Details tab
- changing the subwoofer's volume and preset, and saving to a preset (reading them was tested on a real SB-2000 Pro)

Voice search can't be tested in the simulator, so it needs checking on an iPhone. The same goes for the volume buttons after any change to them.

## Ideas not built

- Volume controls on the Music tab
- Keeping the Google key in the iPhone's Keychain
