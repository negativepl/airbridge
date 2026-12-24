AirBridge 3.7.0 focuses on the Mac app. Setting it up is easier for new users, the island under the notch can be adjusted to your taste, and the batteries of your phone and the devices connected to it are always in view, now also in a widget.

## Setup on the Mac

- **Redesigned first launch.** Four short steps explain what AirBridge does, ask for permissions and pair the phone. The setup window then grows smoothly into the main window.
- **Permissions that work right away.** A permission granted in System Settings is recognised immediately, without restarting the app. macOS asks for each one only when you grant it or use the feature that needs it, and all of them can be skipped.
- **A clear message when something is missing.** If the Mac is not allowed to record its screen, the phone says so instead of showing an empty picture.
- **AirBridge now appears in the Dock by default.** This can be turned off in Settings.

## Island

- **New animation.** The notch widens, drops down and turns into glass, and closes the same way in reverse.
- **More room in the menu bar.** The island is narrower, so it covers fewer menus and icons.
- **Island settings.** Choose its width, its background (glass, dark glass or black) and how long it stays on screen.
- **Preview.** Show any situation, such as an incoming file or a call, on the real island with sample content.

## Batteries and connected devices

- **Batteries widget** for the desktop and Notification Center, in two sizes, with the phone and the devices connected to it.
- **Choose what you see.** The phone now reports every connected Bluetooth device that shares its battery level, not only a watch. In Settings you decide which ones appear and what each one is: a watch, headphones, a game controller or something else.

## Home, photos and files

- **New Home.** Buttons for sending a file, ringing the phone, taking a photo and scanning a document, followed by the latest photos, batteries and storage. The separate Send tab is gone.
- **Smoother photos.** Opening a photo no longer flashes the previous one, and the toolbar icons change with a system animation.
- **Your own folder for received files.** Files are saved in `~/AirBridge` by default, or in any folder you choose. A file with a name that is already taken gets a number instead of replacing the old one.
- **One sound per batch.** Receiving ten photos plays one sound instead of ten.

## Clipboard and notifications

- **Paste from the phone.** Copy text on the phone, press `⌃⌥⌘V` on the Mac and it appears at the cursor. The phone has to be unlocked, and the shortcut can be changed in Settings.
- **Quicker sharing from Android.** Text shared to AirBridge goes straight to the connected Mac.
- **Notification apps.** The list in Settings shows the phone's app icons and responds faster.

## Fixes

- Creating the pairing code no longer freezes the Mac app on a new installation.
- Text copied on the Mac right after receiving text from the phone is sent again.
- The island no longer closes over a new file offer, and each file in a series shows its own progress.
- An interrupted or damaged transfer no longer stays on the island.
- Headphone handoff is no longer marked as beta.

## Updating

Update both apps to 3.7.0. The list of connected devices and pasting from the phone need the new version on both sides.

If Google Play Protect blocks the downloaded APK with "App blocked to protect your device", install it over ADB. The steps are in the [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
