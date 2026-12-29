<p align="center"><img src="docs/images/icon.png" width="96" alt="AudioMaster app icon"></p>
<h1 align="center">AudioMaster</h1>
<p align="center">One iPhone remote for the amplifier, the speakers and the music.</p>

<p align="center">
  <img src="docs/images/zones.png" width="250" alt="Zones tab with switches for the TV and four rooms">
  <img src="docs/images/music.png" width="250" alt="Music tab with artwork, playback controls, seek bar and presets">
  <img src="docs/images/dark.png" width="250" alt="Zones tab in dark mode">
</p>

AudioMaster replaces several separate apps with one. It talks straight to the equipment over home Wi-Fi, and to the subwoofer over Bluetooth, with no account or server of its own.

| Device | What you can control |
| --- | --- |
| **Denon AVR-X2700H** amplifier | Power, source, volume and mute, for the TV and the ceiling speakers |
| **Audioflow 3S-4Z** speaker switch | Each of four rooms, on or off |
| **WiiM Pro Plus** streamer | Play, pause, skip, seek, shuffle, repeat, presets and song search |
| **SVS SB-2000 Pro** subwoofer | Volume and presets |

The TV and four rooms appear as five switches with one volume. The app works out what to change on the amplifier and speaker switch.

These are the only models it has been used with.

## Guides

- **[Using the app](docs/using-the-app.md)**: what each screen and button does
- **[Setting up](docs/setup.md)**: install it on your iPhone, connect your devices and turn on music search
- **[How it works](docs/how-it-works.md)**: code layout, device connections and tests
- **[Decisions and findings](docs/decisions.md)**: why it works this way, and what was learned from the real equipment

## Good to know

- It works only while the iPhone is on the same network as the equipment. The subwoofer needs to be within Bluetooth range instead.
- SVS doesn't publish how its subwoofers are controlled, so a firmware update could break that part.
- Playing a searched song uses an undocumented WiiM feature, so a WiiM or YouTube update could break it.
- This is a personal project. It isn't made or endorsed by Denon, Audioflow, WiiM, SVS or Google.
- The subwoofer's messages were worked out by the [pySVS](https://github.com/logon84/pySVS) project.

The music and artwork in the screenshots are made up.

## License

[MIT](LICENSE): free to use, change and share, as long as you keep the copyright notice.
