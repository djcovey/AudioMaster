# How it works

AudioMaster is a SwiftUI app with no third-party libraries. The screens are in `App`, and everything that talks to a device is in a local Swift package, `Kit`.

For the reasons behind the design, see [Decisions and findings](decisions.md).

```mermaid
flowchart LR
    UI["Screens (App)"] --> Model["AudioModel (Kit)"]
    Model --> Denon["Denon amplifier"]
    Model --> Audioflow["Audioflow switch"]
    Model --> WiiM["WiiM streamer"]
    UI --> Sub["Subwoofer (Kit)"]
    Sub --> SVS["SVS subwoofer"]
    Model --> YouTube["YouTube search"]
    WiiM --> Music["YouTube Music"]
```

| Folder | Contents |
| --- | --- |
| `App` | Screens, voice input, icon and colours |
| `Kit/Sources` | Device connections and app logic |
| `Kit/Tests` | Unit tests, plus optional tests against real equipment |
| `UITests` | Tests that tap through the app in the simulator |
| `Tools/fake_devices.py` | Pretend devices, so the simulator tests don't touch real ones |

## Talking to the devices

| Device | Connection |
| --- | --- |
| Denon | Text commands on TCP port 23 |
| Audioflow | HTTP on port 80 |
| WiiM playback | HTTPS on port 443, with the WiiM's self-signed certificate |
| WiiM queue | UPnP on port 49152 (undocumented) |
| SVS subwoofer | Bluetooth LE messages (undocumented) |

While it's open, the app reads the state of every device except the subwoofer about every 4 seconds. The subwoofer is read when the app connects to it, on the Zones or Details tab, and after each change. After most changes it reads the state back, so the screen shows what the device actually did.

**Amplifier safeguards**

- Every command is checked against a fixed list before it is sent.
- The command that switches the whole amplifier isn't on the list. Each zone is switched separately.
- The app never sets a zone above its maximum volume.

**Subwoofer safeguards**

- The app can only build messages that read, set the volume, or load or save a preset. It can't change other settings directly.
- It saves to a preset only when everything except the volume already matches.
- Each preset is read again just before loading, and an empty one is refused.

## Playing a searched song

In testing, the WiiM wouldn't play a single song sent to its queue, but it would play a playlist. So the app:

1. searches YouTube with the owner's key
2. asks YouTube for a temporary playlist holding only the chosen song
3. gives that playlist to the WiiM, which plays it using its own YouTube Music sign-in
4. checks that the right song is in the queue and playing

## Tests

### Unit tests

```sh
cd Kit && swift test
```

These don't contact real equipment.

### Simulator tests

Start the pretend devices, then run the tests from another Terminal window. Change the simulator name to one you have.

```sh
python3 Tools/fake_devices.py
```

```sh
xcodebuild test -project AudioMaster.xcodeproj -scheme AudioMaster \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The simulator has no Bluetooth, so the app uses `PretendSubwoofer` there. It stays out of reach unless the app is launched with `-pretendSub YES`.

Restart the pretend devices before each run, because the tests expect them in their starting state.

To run tests on two simulators at once, start a second set with `PORT_SHIFT=100` and pass `TEST_RUNNER_FAKE_SHIFT=100` to the second test run. Three at once overloaded a 10-core Mac.

### Tests on real equipment

These are off unless you ask for them. Run them from the `Kit` folder.

```sh
# Reads your devices without changing them. Also contacts YouTube and Google.
AUDIOMASTER_LIVE=1 swift test --filter Live
```

> [!WARNING]
> The next command operates real equipment and plays sound through every speaker. It uses volume 20 and then tries to put everything back. Use your devices' addresses, in this order.

```sh
AUDIOMASTER_LIVE_CONTROL="denon-address,audioflow-address,wiim-address" swift test --filter LiveControl
```
