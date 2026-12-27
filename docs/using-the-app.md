# Using the app

AudioMaster has three tabs: **Music** for the WiiM, **Zones** for the TV and rooms, and **Status** for checking the equipment. It always opens on Music.

- [Music](#music)
- [Finding a song](#finding-a-song)
- [Zones](#zones)
- [Status](#status)
- [Settings](#settings)
- [If something isn't working](#if-something-isnt-working)

## Music

<img src="images/music.png" width="280" align="right" alt="Music tab">

- **Play** also turns on the rooms you used last and sets them to CBL/SAT, so you can hear the music. The first time, that's the Living room. Choosing a preset or a searched song does the same. Nothing changes if a room is already on, or if the TV is already playing the WiiM.
- **Shuffle and repeat** sit on either side of the main controls. A dot underneath means it's on. Repeat steps through off, all and one.
- **Seek bar:** drag and let go to jump. It's greyed out for anything without a set length, such as live radio.
- **Browse in WiiM Home** opens WiiM's own app, where you can browse your music services.
- **Presets** are the ones saved in WiiM Home. Tap one to play it.

If the WiiM can't be heard anywhere, a reminder appears here.

<br clear="right">

## Finding a song

<img src="images/search.png" width="280" align="right" alt="Search results for midnight coast">

1. Type a song or artist, or tap the microphone and say it.
2. Tap a match to play it.

Nothing plays until you choose, so your current music carries on while you look.

Tap the **radio waves** beside a match to play a mix of similar songs instead.

To close the list, tap anywhere outside it.

To leave the search box without searching, tap anywhere else or scroll. What you typed stays there.

A chosen song **replaces the WiiM's queue**. When it ends, the music stops unless repeat is on.

Search needs a [free Google key](setup.md#turn-on-music-search). Without one, the app copies your words and opens WiiM Home so you can paste them into its search.

<br clear="right">

## Zones

<img src="images/zones.png" width="280" align="right" alt="Zones tab">

**The three status marks** show whether the app can reach each device. Green means connected.

**The five switches** are the TV and four rooms. Orange means on. If the TV is on but playing something other than the WiiM, its button is grey and says what, such as **On · TV Audio**.

**Tapping the TV while rooms are playing** makes it join them, on the same source and volume. Tap again and it goes back to how it was: on with its old source and volume, or off. The amplifier takes a few seconds, so the button shows a spinner until it's done. With every room off, the button just turns the TV on or off.

The app switches the amplifier and speakers to match.

**One volume and mute** control everything that's playing the same source. If the TV and rooms are on different sources, they control only the rooms. If only the TV has the WiiM, they control the TV instead.

When the TV and rooms play the same source, whichever joins takes the volume already playing. If that's above either zone's maximum in Settings, everything comes down to that maximum.

**The iPhone's volume buttons** do the same as the slider, on every tab, while the app is open and something is on. The new volume shows for a moment if you're on another tab. The phone's own volume stays where it was. When nothing is on, or the app isn't on screen, the buttons control the phone as usual.

**Turning off the last place that can hear the WiiM** also pauses the music.

Rooms turned off within a minute of each other count as used together, so Play brings them all back.

<br clear="right">

## Status

<img src="images/status.png" width="280" align="right" alt="Status tab">

This shows what the amplifier and speaker switch report themselves, for fine tuning or if something gets out of step. Amp Zone 1 is the TV and Amp Zone 2 is all the rooms.

**Sources** are chosen here. The app expects the WiiM on the amplifier's **CBL/SAT** input. All four rooms share one source, because they share one amplifier zone. TV Audio isn't offered for the rooms, because the amplifier ignored it there.

Each control here changes **only that one thing**, so you can set a different source or volume for the TV and the rooms. The Zones tab then shows both volumes, such as **40–48**, if they're on the same source. Changing the volume there makes them the same again. A room can be heard when its speaker output and Amp Zone 2 are both on.

If a device can't be reached, this tab says so instead of showing old values. Pull down to check again.

If the amplifier is on with every room off, the Zones tab says **Amp on, no rooms selected**. Turn on a room there, or turn off Amp Zone 2 here.

<br clear="right">

## Settings

<img src="images/settings.png" width="280" align="right" alt="Settings screen">

Tap the gear at the top left.

- **Devices:** each device's network address. **Find devices** searches your network if one has changed.
- **Maximum volume:** the loudest the app will set each zone. The amplifier's own remote can still go louder.
- **Music search:** your Google key.
- **Zone names** and **Speaker names:** call them whatever you like. Clear a box to go back to the original name.

<br clear="right">

## If something isn't working

| Problem | Try this |
| --- | --- |
| No device can be reached | Check that the iPhone is on your home Wi-Fi and any VPN is off. Then open the iPhone's **Settings > Privacy & Security > Local Network** and check that AudioMaster is on. |
| One device can't be reached | Check that it has power, then use **Find devices**. |
| The Denon can't be reached in standby | Set the amplifier's **Network Control** setting to **Always On**. |
| "The WiiM couldn't play…" | Try another match. Check that YouTube Music is signed in on the WiiM. |
| "You've used today's free YouTube searches" | They reset overnight. |
| The app won't open after a week | It was installed with a free Apple ID. [Install it again](setup.md#renewing-the-app). |
