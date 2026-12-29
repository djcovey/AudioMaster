# Using the app

AudioMaster has three tabs: **Music** for the WiiM, **Zones** for the TV and rooms, and **Details** for the subwoofer and for checking the equipment. It always opens on Music.

- [Music](#music)
- [Finding a song](#finding-a-song)
- [Zones](#zones)
- [Details](#details)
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

**The four status marks** show whether the app can reach each device. Green means connected and red means there's a problem. SVS is the subwoofer, and turns grey instead of red when it can't be reached, because it's often just asleep.

**The five switches** are the TV and four rooms. Orange means on. If the TV is on but playing something other than the WiiM, its button is grey and says what, such as **On · TV Audio**.

**Tapping the TV while rooms are playing** makes it join them, on the same source and volume. Tap again and it goes back to how it was: on with its old source and volume, or off. The amplifier takes a few seconds, so the button shows a spinner until it's done. With every room off, the button just turns the TV on or off.

The app switches the amplifier and speakers to match.

**One volume and mute** control everything that's playing the same source. If the TV and rooms are on different sources, they control only the rooms. If only the TV has the WiiM, they control the TV instead.

When the TV and rooms play the same source, whichever joins takes the volume already playing. If that's above either zone's maximum in Settings, everything comes down to that maximum.

**The iPhone's volume buttons** do the same as the slider, on every tab, while the app is open and something is on. The new volume shows for a moment if you're on another tab. The phone's own volume stays where it was. When nothing is on, or the app isn't on screen, the buttons control the phone as usual.

**Turning off the last place that can hear the WiiM** also pauses the music.

Rooms turned off within a minute of each other count as used together, so Play brings them all back.

<br clear="right">

## Details

<img src="images/details.png" width="280" align="right" alt="Details tab with the subwoofer at the top">

### Subwoofer

- **Volume** goes from -60 dB up to the maximum in Settings, which starts at -10 dB. The iPhone's volume buttons don't change it.
- **Presets** are the three saved on the subwoofer, plus **Default**, the factory settings. Each has its own volume, so **choosing one can make the subwoofer louder or quieter**. If a preset is louder than your maximum, the app turns the volume down to it straight afterwards.
- **The orange preset** is the one that matches the current sound, whatever the volume. The subwoofer doesn't say which one was loaded. If several are identical, the last one chosen in this app is shown, or none.
- **A faded preset** has nothing saved in it, so it can't be chosen.
- **Open SVS app** is for everything else, including [changing a preset](#changing-a-preset). It opens the App Store page, where you tap **Open**, because other apps can't open the SVS app directly. To skip that page, set up [a shortcut](setup.md#open-the-svs-app-with-a-shortcut).

If the current settings aren't in any preset the app knows, it asks before replacing them.

The subwoofer accepts **one connection at a time**. AudioMaster connects while Zones or Details is open, and lets go on Music or when you leave the app. The small mark beside the card's title is green when connected. If it says **Not connected**, tap it to see why. Then close the SVS app, move closer, or play something to wake the subwoofer.

#### Changing a preset

**To change only its volume,** tap the preset, set the volume, then press and hold the preset and tap **Save**. If the current sound is different from that preset, the app won't save, because the subwoofer would store the other settings too.

**To change anything else,** use the SVS app. A preset holds the volume, low pass filter, three EQ bands, room gain, phase and polarity. The display and standby settings aren't switched with it.

1. In the SVS app, set the sound the way you want it.
2. Tap the up arrow at the bottom and choose to save to a preset.
3. Pick Movie, Music or Custom, and confirm. This replaces what was in it.

These steps come from [another owner's post](https://www.avforums.com/threads/svs-app.2284250/post-30153994), so the wording in the app may differ. AudioMaster shows the change the next time you open Details.

### Amplifier and speakers

This shows what the amplifier and speaker switch report themselves, for fine tuning or if something gets out of step. Amp Zone 1 is the TV and Amp Zone 2 is all the rooms.

**Sources** are chosen here. The app expects the WiiM on the amplifier's **CBL/SAT** input. All four rooms share one source, because they share one amplifier zone. TV Audio isn't offered for the rooms, because the amplifier ignored it there.

Each amplifier and speaker control here changes **only that one thing**, so you can set a different source or volume for the TV and the rooms. The Zones tab then shows both volumes, such as **40–48**, if they're on the same source. Changing the volume there makes them the same again. A room can be heard when its speaker output and Amp Zone 2 are both on.

If a device can't be reached, this tab says so instead of showing old values. Pull down to check again.

If the amplifier is on with every room off, the Zones tab says **Amp on, no rooms selected**. Turn on a room there, or turn off Amp Zone 2 here.

<br clear="right">

### Changing the order of the cards

1. Press and hold any card, away from its controls.
2. Drag the handles into the order you want.
3. Tap **Done**.

## Settings

<img src="images/settings.png" width="280" align="right" alt="Settings screen">

Tap the gear at the top left.

- **Devices:** each device's network address. **Find devices** searches your network if one has changed.
- **Maximum volume:** the loudest the app will set each zone and the subwoofer. The amplifier's remote and the SVS app can still go louder.
- **Music search:** your Google key.
- **SVS app:** open it with a shortcut instead of its App Store page.
- **Zone names** and **Speaker names:** call them whatever you like. Clear a box to go back to the original name.

<br clear="right">

## If something isn't working

| Problem | Try this |
| --- | --- |
| No device can be reached | Check that the iPhone is on your home Wi-Fi and any VPN is off. Then open the iPhone's **Settings > Privacy & Security > Local Network** and check that AudioMaster is on. |
| One device can't be reached | Check that it has power, then use **Find devices**. |
| The subwoofer can't be found | Play something to wake it, move closer and close the SVS app on every phone. Check that Bluetooth is on, and that AudioMaster is allowed in the iPhone's **Settings > Privacy & Security > Bluetooth**. |
| The Denon can't be reached in standby | Set the amplifier's **Network Control** setting to **Always On**. |
| "The WiiM couldn't play…" | Try another match. Check that YouTube Music is signed in on the WiiM. |
| "You've used today's free YouTube searches" | They reset overnight. |
| The app won't open after a week | It was installed with a free Apple ID. [Install it again](setup.md#renewing-the-app). |
