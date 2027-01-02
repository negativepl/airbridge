<p align="center">
  <img src="docs/logo.png" alt="AirBridge" width="120" height="120" />
</p>

<h1 align="center">AirBridge</h1>

<p align="center">
  <strong>An Android phone and a Mac, working together over local Wi-Fi.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26+-black?logo=apple" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/Android-10+-3DDC84?logo=android&logoColor=white" alt="Android 10+" />
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2" />
  <img src="https://img.shields.io/badge/Kotlin-2.4-7F52FF?logo=kotlin&logoColor=white" alt="Kotlin 2.4" />
  <img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT License" />
  <img src="https://img.shields.io/github/v/release/negativepl/airbridge" alt="Latest release" />
</p>

<p align="center">
  <a href="https://github.com/negativepl/airbridge/releases/latest"><strong>Download the latest release</strong></a>
</p>

<p align="center">
  <img src="docs/screenshots/hero.jpg" alt="AirBridge on a Mac and on an Android phone, each showing the other device" width="100%" />
</p>

<p align="center"><sub>Screenshots use generated demo data. Names, messages, files and photos are fictional.</sub></p>

---

AirBridge connects an Android phone and a Mac over the local network: notifications, Live Activities, calls, clipboard, files, photos, SMS, Bluetooth headphones and screen sharing in both directions. There are no cables, accounts or cloud services. All traffic is TLS-encrypted and stays on your network.

It is an open-source alternative to Phone Link, KDE Connect and Intel Unison, built for the Android and macOS combination. Both apps are native: SwiftUI on macOS and Jetpack Compose with Material 3 Expressive on Android, sharing one protocol.

## Contents

- [Features](#features)
- [Security and privacy](#security-and-privacy)
- [Download](#download)
- [FAQ](#faq)
- [Tested on](#tested-on)
- [How it works](#how-it-works)
- [Building from source](#building-from-source)
- [Android permissions](#android-permissions)

---

## Features

### Getting started

A short setup on the Mac explains what AirBridge does, asks for the optional permissions and pairs the phone with a QR code. Every permission can be skipped and granted later in Settings, and AirBridge notices the change right away.

<p align="center">
  <img src="docs/screenshots/macos/setup.jpg" alt="Setup on the Mac: welcome, permissions and pairing" width="100%" />
</p>

### Home and menu bar

<table>
  <tr>
    <td width="58%" valign="top">
      <p>Home on the Mac shows the connected phone with buttons to send a file, ring the phone, take a photo or scan a document. Below them are the latest photos, the files last sent or received, and the batteries of the phone and the devices connected to it. The phone's storage, the network address and Disconnect are behind the info button.</p>
      <p>The menu bar item lists the same devices and gives quick access to Ring Phone, Scan Document and Take Photo.</p>
      <p>On the phone, the home screen shows the connected Mac with its wallpaper and battery, live processor, memory and disk use, a headphones card and recent activity.</p>
      <p>One Mac can pair with several phones and keep them connected at the same time. A device switcher chooses which phone Photos, Files, Messages and transfers apply to.</p>
    </td>
    <td width="42%" align="center" valign="top">
      <img src="docs/screenshots/macos/menu.jpg" alt="Menu bar item with the phone, a watch, headphones and quick actions" width="340" />
    </td>
  </tr>
</table>

### Batteries

The Batteries widget keeps the charge of the phone and the devices connected to it, such as a watch or headphones, on the Mac's desktop or in Notification Center. It comes in a small and a medium size.

Settings lists every device connected to the phone that reports its battery level. Choose which ones appear in the menu, on Home and in the widget, and correct the type of any device the phone reports wrongly.

<table>
  <tr>
    <td width="52%" align="center"><img src="docs/screenshots/macos/widget.jpg" alt="Batteries widget in the small and medium size" width="430" /></td>
    <td width="48%" align="center"><img src="docs/screenshots/macos/settings-devices.png" alt="Settings with the devices connected to the phone" width="400" /></td>
  </tr>
</table>

### Files

- **Sending:** in both directions, and the receiver always accepts or declines first. Transfers show their speed and remaining time, can be cancelled, and are verified with a SHA-256 checksum.
- **Phone storage on the Mac:** a Finder-style browser with a sortable list and an icon view, Back and Forward, Quick Look, thumbnails, downloading, and drag-and-drop upload into the open folder.
- **Mac files on the phone:** browse the Mac's folders with thumbnails, download files and upload into the current folder.
- **Received files:** the Mac saves them in `~/AirBridge` or a folder of your choice, and never overwrites a file with the same name.

<p align="center">
  <img src="docs/screenshots/macos/files.png" alt="Phone storage browsed on the Mac" width="620" />
</p>

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/android/files.png" alt="Mac files on the phone" width="200" /></td>
    <td align="center"><img src="docs/screenshots/android/pictures.png" alt="Mac Pictures folder with thumbnails" width="200" /></td>
    <td align="center"><img src="docs/screenshots/android/transfer.png" alt="Transfer in progress on the phone" width="200" /></td>
  </tr>
</table>

### The island under the notch

On Macs with a notch, AirBridge uses the area around it as an island. Transfers show their progress there, and an incoming call appears there with Answer and Decline.

- **File shelf:** clicking the left side of the notch opens a shelf for files to send to the phone. Files can be dragged onto it.
- **Clipboard history:** clicking the right side opens recent clipboard entries from both devices, marked with where each came from.
- **Basket:** shaking a dragged file anywhere on screen opens a small basket that holds it for the shelf.
- **Send to Phone in Finder:** right-clicking files or folders in Finder offers Send to Phone. Files go as they are, and each folder goes as one ZIP file.
- **Quick Drop:** a global shortcut (`⌃⌥⌘A` by default) opens the shelf from anywhere, or a drop zone when the shelf is turned off.

On Macs without a notch, the island appears at the top edge of the screen.

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/macos/island-sending.jpg" alt="Island showing a file being sent to the phone" width="400" /></td>
    <td align="center"><img src="docs/screenshots/macos/island-call.jpg" alt="Island showing an incoming call with Answer and Decline" width="400" /></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/macos/island-shelf.jpg" alt="File shelf on the island" width="400" /></td>
    <td align="center"><img src="docs/screenshots/macos/island-clipboard.jpg" alt="Clipboard history on the island" width="400" /></td>
  </tr>
</table>

Settings control the island's width, its background (glass, dark glass or black) and how long it stays on screen. A preview shows any situation, such as an incoming file or call, on the real island with sample content. The shelf, the clipboard history and the basket can each be turned off.

<p align="center">
  <img src="docs/screenshots/macos/settings-island.png" alt="Island settings with width, background, display time and preview" width="620" />
</p>

### Photos

Browse the phone's photo library on the Mac in a Photos-style grid. Open a photo to zoom and rotate it, see its details in the Info inspector, download the original in full resolution, or delete it from the phone.

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/macos/gallery.png" alt="Photo grid on the Mac" width="400" /></td>
    <td align="center"><img src="docs/screenshots/macos/gallery-photo.png" alt="Photo viewer with the Info inspector" width="520" /></td>
  </tr>
</table>

### Messages

Read and reply to SMS conversations on the Mac, with contact names and search. Short-code senders are read-only. Messages are loaded from the phone on demand and are not stored on the Mac.

<p align="center">
  <img src="docs/screenshots/macos/messages.png" alt="SMS conversations on the Mac" width="620" />
</p>

### Screen sharing

- **Phone screen on the Mac:** the Android screen appears in a Mac window for viewing. Capturing the phone screen always goes through the Android system consent prompt.
- **Mac screen on the phone:** the Mac's main screen streams to the phone, where it can be zoomed and panned. The Mac is controlled from a trackpad panel (one finger clicks, two fingers right-click, a two-finger drag scrolls) and the phone's keyboard.
- **Phone as a second display:** macOS gets a virtual Retina display shaped to the phone's screen.
- **Low latency:** hardware HEVC encoding, with H.264 as an option. Each mode has its own frame rate, bitrate and codec settings. The resolution of the phone's screen and the interface size of the second display can be changed too.

<table>
  <tr>
    <td width="70%" align="center"><img src="docs/screenshots/macos/mirror.png" alt="Screen Sharing on the Mac with three modes" width="560" /></td>
    <td width="30%" align="center"><img src="docs/screenshots/android/mac-screen.png" alt="The Mac's screen on the phone, with the trackpad and keyboard buttons" width="200" /></td>
  </tr>
</table>

### Notifications and calls

Phone notifications appear on the Mac as native macOS notifications. Settings list the phone's apps with their icons, and each app can be turned off. Apps that support inline replies, such as WhatsApp, can be answered directly from the notification on the Mac.

When a call rings on the phone, the Mac shows the caller with Answer and Decline. These press the same buttons as the phone's own call notification, so the call itself stays on the phone and is heard through its speaker, earpiece or connected headphones. The Mac does not carry call audio. If your headphones are connected to the Mac, answering there moves them to the phone so you can take the call in them.

### Live Activities

When an app on the phone shows an Android Live Update, such as a food delivery or a ride, the Mac shows it as a native Live Activity in the menu bar.

- **In the menu bar:** the app's icon with the time left, the progress or a short status, such as "4 min" or "95%". Clicking it shows the title, the details and a progress bar.
- **Stopwatch and timer:** on Android 17, the stopwatch and timers of the phone's Clock app run live in the menu bar too.
- **On the island:** a new activity appears there for a few seconds when it starts.
- **Always in step with the phone:** the activity changes as the phone's does, and disappears when it ends there.
- **Your choice:** turn off Show Live Activities from the phone in Settings, or turn off single apps in the list of notification apps.

| | Requirement |
|---|---|
| **Phone** | Android 16 QPR1 or later, with notification access for AirBridge. The app has to use Live Updates; ordinary notifications stay notifications. |
| **Mac** | macOS 27.3 or later. On earlier versions, the AirBridge menu lists the activities instead. |

This has been tested only on stock Android, on a Pixel 11 Pro. Phones from other makers may not work, in particular Samsung, which has its own version of this feature.

### Clipboard and links

Text copied on the Mac is placed on the phone's clipboard automatically, as plain text. Android does not let background apps read the clipboard, so the Mac asks for it when you paste: copy a text on the phone, press `⌃⌥⌘V` on the Mac, and it appears at the cursor. The phone has to be unlocked, AirBridge needs Display over other apps on the phone, and pasting needs the Accessibility permission on the Mac; without that the text is only copied. Text can also be sent from the phone with Send to Mac in the text-selection menu, the Share sheet, or the Send clipboard action in the app, widget and Quick Settings tile. The phone keeps a history of sent and received clipboard text.

Links shared to AirBridge from any Android app open on the Mac straight away, in the browser you are using at that moment. Settings can pin this to the default browser or a specific one.

<table>
  <tr>
    <td width="62%" valign="top">
      <h3>Scan and photo with the phone</h3>
      <p>Choose Scan Document with Phone or Take Photo with Phone in the menu bar item or in the File menu. The phone opens Google's document scanner, which detects the page edges, crops and straightens the page and can scan several pages into one PDF, or the camera. The result is saved on the Mac and copied to the clipboard, ready to paste. The phone needs to be unlocked; if the scanner cannot open on its own, a notification on the phone opens it.</p>
      <h3>Headphone handoff</h3>
      <p>Move Bluetooth headphones between the phone and the Mac with one click. Both devices coordinate the switch, so headphones that connect to one device at a time, such as Galaxy Buds, switch reliably. AirBridge can optionally offer to switch when playback starts on the other device. Nothing moves without confirmation.</p>
      <p>Known limitation: some LE Audio headphones, such as Galaxy Buds4 Pro, may not release cleanly when moving away from the Mac, because macOS gives apps access only to the classic Bluetooth link. In that case, reconnect them manually.</p>
    </td>
    <td width="38%" align="center" valign="top">
      <img src="docs/screenshots/android/activity.png" alt="Phone home screen with headphones and activity" width="220" />
    </td>
  </tr>
</table>

### Settings and integration

- Devices on the same Wi-Fi find each other automatically over Bonjour.
- **macOS:** menu bar item, Launch at Login, and the Batteries widget, and settings for the shortcuts, download folder, sounds, the island and headphones.
- **Android:** a Share sheet target, home screen widgets, Quick Settings tiles (send clipboard, file or photo, scan, Mac screen), guided setup for permissions and pairing, and dynamic colour.

### Languages

Both apps are available in nine languages: English, German, French, Spanish, Italian, Portuguese (Brazil), Polish, Ukrainian and Czech. They follow the system language. On Android 13 and later, a different language can be chosen for AirBridge alone in the system settings.

Corrections to translations are welcome in [Issues](https://github.com/negativepl/airbridge/issues).

---

## Security and privacy

- **TLS on every channel:** control, file transfer and screen streams.
- **Certificate pinning:** the pairing QR code carries the fingerprint of the Mac's certificate, and the phone connects to nothing else.
- **Ed25519 authentication:** every reconnection is signed and accepted only within a 30-second window. On Android the private key is stored encrypted with an AES key held in the AndroidKeyStore.
- **Local only:** no telemetry, analytics or accounts, and the devices talk to each other only on the local network.

---

## Download

The latest builds are on the [Releases](https://github.com/negativepl/airbridge/releases/latest) page. The apps do not check for updates on their own; new versions are published there.

| Platform | File | Requirement |
|---|---|---|
| **macOS** | `AirBridge.dmg` | macOS 26 (Tahoe) or later, Apple Silicon |
| **Android** | `AirBridge.apk` | Android 10 (API 29) or later |

- **macOS:** the app is self-signed. The first time, right-click it and choose **Open**. Permissions are kept across updates.
- **Android:** allow installing unknown apps from your browser or file manager.

AirBridge is not on Google Play because it relies on persistent foreground services that do not fit Google Play's foreground service policy.

### If Google Play Protect blocks the installation

On some phones, opening the downloaded APK ends with a Google Play Protect dialog that says **"App blocked to protect your device"** and offers only an **OK** button. This is Play Protect's enhanced fraud protection. It blocks apps downloaded through a browser, messaging app or file manager when they declare sensitive permissions. AirBridge declares SMS access and notification access, because the features listed under [Android permissions](#android-permissions) need them.

Installing over ADB from a computer is not affected by this check:

1. Install the Android platform tools on the computer. On macOS: `brew install android-platform-tools`. For other systems, download them from [developer.android.com](https://developer.android.com/tools/releases/platform-tools).
2. On the phone, open **Settings > About phone** and tap **Build number** seven times to unlock developer options. Then turn on **USB debugging** in **Developer options** (under **Settings > System** on Pixel, directly in **Settings** on Samsung).
3. Connect the phone with a USB cable and accept the **Allow USB debugging** prompt on the phone.
4. Download `AirBridge.apk` to the computer and install it:

   ```bash
   adb install -r AirBridge.apk
   ```

The command prints `Success` when the app is installed. Use the same command to install later versions; `-r` keeps the app's data and pairing. USB debugging can be turned off again afterwards.

---

## FAQ

### Why does screen sharing stutter about twice a second?

On Wi-Fi, the usual cause is macOS, not AirBridge. AirDrop, AirPlay, Handoff and similar Apple features use a direct wireless link called AWDL. It meets other Apple devices on fixed Wi-Fi channels (6, 44 and 149), and the Mac has to leave the router's channel to reach them. Each time, the network connection pauses.

On a MacBook Pro (M5 Max) with macOS 27.3.1, these pauses came every 524 ms and lasted up to about 80 ms. They also appeared between the Mac and the router with no phone involved, while the phone's own connection to the router stayed steady. With AWDL turned off, the pauses were gone, and the Mac's screen on the phone went from about 48 to 54 frames per second. The codec makes no difference.

What you can do:

- **Connect the Mac to the router with an Ethernet cable.** The Mac's traffic then no longer goes through Wi-Fi.
- **Turn AWDL off for a while.** Run this in Terminal:

  ```bash
  sudo ifconfig awdl0 down
  ```

  AirDrop, AirPlay, Handoff, Sidecar and Universal Control stop working until it is on again. macOS can turn it back on by itself, for example after sleep or a restart. To turn it on yourself, run `sudo ifconfig awdl0 up`.

Turning off AirDrop, Handoff, AirPlay Receiver, Continuity Camera and iPhone widgets in System Settings did not stop the pauses on the Mac tested above.

---

## Tested on

| Device | OS |
|---|---|
| Samsung Galaxy Z Fold7 | One UI 9 (Android 17), One UI 8.5 (Android 16) |
| Google Pixel 11 Pro | Android 17, Android 18 (Developer Preview) |
| OPPO Find X9 Ultra | ColorOS 16 (Android 16) |
| OPPO Find N6 | ColorOS 16 (Android 16) |
| Samsung Galaxy M31s * | Android 12 |
| MacBook Pro 16″ (M1 Max) | macOS 26 (Tahoe), macOS 27 (beta) |
| MacBook Pro 16″ (M4 Max) | macOS 26 (Tahoe) |
| MacBook Pro 16″ (M5 Max) | macOS 27.3.1 |
| MacBook Air (M5) * | macOS 27 |

\* Pairing and headphone handoff confirmed by a user in [issue #2](https://github.com/negativepl/airbridge/issues/2).

Other recent Android phones and Apple Silicon Macs should work as well.

---

## How it works

The Mac runs three TLS servers and advertises itself over Bonjour. The phone always opens the connections.

| Channel | Port | Purpose |
|---|---|---|
| Control WebSocket | 8765 | Clipboard, notifications, calls, photos, SMS, files, device info |
| HTTPS | 8766 | File transfers in both directions |
| Mirror WebSocket | 8767 | Screen video and input |

Pairing takes a single QR code scan: on the Mac, open Settings, choose Add Device, and scan the code with the phone. After that, paired devices connect automatically whenever they are on the same network. The protocol is described in [docs/protocol.md](docs/protocol.md).

---

## Building from source

Requirements: macOS 26 with Xcode 26 or later, and JDK 17 or later.

```bash
# macOS
cd macos/Airbridge && swift build -c release

# Android
cd android/Airbridge && ./gradlew assembleRelease
```

For development installs, use `scripts/dev-install.sh` on macOS and `./gradlew installDebug` on Android.

---

## Android permissions

Each permission is explained during setup. Most are optional, and declining one turns off only the feature that needs it.

| Permission | Purpose |
|---|---|
| Notifications | Transfer progress and incoming file requests |
| Notification access | Showing phone notifications, Live Activities and incoming calls on the Mac |
| All files access | Browsing and transferring files across the phone's storage |
| Photos | Browsing the photo library from the Mac |
| SMS and contacts | Reading and sending SMS from the Mac, with contact names |
| Phone | Telling a ringing call from an ongoing one, and answering or declining it from the Mac |
| Display over other apps | Starting screen sharing and scans requested by the Mac while the app is in the background |
| Camera | Scanning the pairing QR code and taking photos for the Mac |
| Screen capture | Sharing the phone screen |
| Bluetooth | Headphone handoff and showing the batteries of connected devices |

---

## Credits

- **Author:** [Marcin Baszewski](https://github.com/negativepl)
- **AI:** built with [Claude](https://claude.ai) by Anthropic

## License

MIT License. See [LICENSE](LICENSE) for details.
