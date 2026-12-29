# Setting up

You need:

- a Mac with a recent version of Xcode
- an iPhone with iOS 18 or later
- an Apple ID (a free one is fine)

## Install the app

1. Open `AudioMaster.xcodeproj` in Xcode.
2. Select the **AudioMaster** target, then **Signing & Capabilities**. Choose your own team and change the bundle identifier to something unique.
3. If your iPhone's iOS version isn't accepted, lower **Minimum Deployments** under **General**. The code supports iOS 18.
4. Connect your iPhone, choose it at the top of the window and press **Run**.
5. If the iPhone says "Untrusted Developer", go to **Settings > General > VPN & Device Management** and trust your Apple ID.
6. Open the app and allow it to find devices on your local network.

### Renewing the app

With a free Apple ID, the app stops opening 7 days after it was signed. Press **Run** in Xcode again to renew it. Your settings are kept.

## Connect your devices

The built-in addresses are for the author's home, so you need to set your own.

1. Open **Settings** in AudioMaster and tap **Find devices**.
2. If a device isn't found, type in its address.

Give each device a fixed address in your router, so it doesn't change later.

An SVS subwoofer needs no address. Open the **Details** tab near it and allow Bluetooth when asked. The app uses the first SVS subwoofer it finds.

To build in your own addresses, edit `defaultAddress` in `Kit/Sources/AudioMasterKit/AudioModel.swift`.

The room buttons show outputs in the order A, B, D, C to suit the author's rooms. To change that, edit `speakerButtons` in the same file.

## Open the SVS app with a shortcut

This is optional. The SVS app has no link that other apps can use, but Apple's Shortcuts app can open it.

1. In **Shortcuts**, tap **+** and add the **Open App** action.
2. Choose **SVS** as the app.
3. Name the shortcut exactly **Open SVS**.
4. In AudioMaster, turn on **Settings > SVS app > Open with a shortcut**.

Shortcuts appears for a moment on the way to the SVS app.

## Turn on music search

Search uses Google's YouTube service with your own free key, which allows about 100 searches a day. Playing the songs also needs **YouTube Music signed in on the WiiM**, through the WiiM Home app.

1. Sign in to the [Google Cloud console](https://console.cloud.google.com) and create a project. You don't need to turn on billing.
2. Find **YouTube Data API v3** and click **Enable**.
3. Go to **APIs & Services > Credentials > Create credentials > API key**.
4. Restrict the key to **YouTube Data API v3**. Leave the application restriction as **None**.
5. In AudioMaster, paste the key into **Settings > Music search**.

Treat the key like a password. Don't put it in the code or commit it.

## Privacy and security

- Your Google key is saved in the app's settings on the iPhone, not in the Keychain, and may be included in phone backups. It is sent only to Google.
- Search words go to Google. Apple may process voice searches on its servers.
- The app controls these devices without a password, so anyone on your Wi-Fi may be able to as well. The same goes for the subwoofer and anyone within Bluetooth range. Don't open them to the internet through your router.
