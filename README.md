# AudioMaster

An iPhone remote for a home audio setup, over local Wi-Fi:

- **Denon AVR-X2700H** amplifier: power, source, volume and mute for Zone 1 and Zone 2
- **Audioflow 3S-4Z** speaker switch: each of the four outputs on or off
- **WiiM Pro Plus** streamer: playback, seek, shuffle, repeat, presets, and song search by typing or voice

All On and All Off work across the devices, zones can be renamed, and the zone cards can be reordered with a long press.

## Install

1. Open `AudioMaster.xcodeproj` in Xcode. The app needs iOS 18 or later.
2. Under **Signing & Capabilities**, choose your own team and change the bundle identifier.
3. Choose your iPhone and press Run.

With a free Apple ID the app stops opening after 7 days. Run it from Xcode again to renew it.

The default device addresses are in `Kit/Sources/AudioMasterKit/AudioModel.swift`. They can also be changed in the app's Settings.

## Music search

Search needs your own Google API key with **YouTube Data API v3** enabled. Paste it into the app under **Settings > Music search**. It is stored on the phone and is not part of this repo. Without a key, search copies the words and opens the WiiM Home app.

Playing a found song uses the WiiM's own queue service, which is undocumented, and needs YouTube Music signed in on the WiiM. A WiiM or YouTube update could break it.

## Layout

| Folder | Contents |
| --- | --- |
| `App` | SwiftUI screens |
| `Kit` | Swift package with the device clients and app logic, plus unit tests |
| `UITests` | Simulator tests |
| `Tools/fake_devices.py` | Pretend devices for the simulator tests |

## Tests

```sh
cd Kit && swift test
```

This doesn't contact real equipment. Two sets of tests do, and are off by default:

- `AUDIOMASTER_LIVE=1` reads from the devices, and contacts YouTube and Google.
- `AUDIOMASTER_LIVE_CONTROL=denon,audioflow,wiim` **changes real equipment**, including power and volume.
