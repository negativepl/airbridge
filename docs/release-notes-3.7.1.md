AirBridge 3.7.1 fixes pairing on older Android versions. It also speaks nine languages, sends files to the phone straight from Finder and has a sidebar that collapses to icons.

## Pairing and older Android versions

- **Pairing works from Android 10.** AirBridge relied on an encryption key type that Android 10 and 12 do not provide, so the phone never sent its pairing request and the Mac showed nothing. The app now includes its own implementation and no longer depends on the Android version. Phones that are already paired stay paired.
- **A clear result.** The phone reports a successful pairing only after the Mac has confirmed it. If pairing fails, the phone states the reason and offers to scan again. The Mac now also answers when a code is no longer valid, so the phone does not wait for the time limit.
- **Permissions on Android 12 and earlier.** The setup screen showed permissions as granted without asking for them.
- **Files and photos on Android 10.** Receiving and browsing files, listing photos and deleting them from the Mac now work.
- **Screen sharing.** AirBridge no longer forces a video setting that the encoders and decoders of older phones can reject.
- **Status bar on Android 12.** With the light theme, the clock and icons above Home were white on a light background. They are now dark.
- **Macs that never accepted a connection.** About one new installation in 200 created a security certificate that macOS cannot use, and kept it. No phone could connect to that Mac. AirBridge now checks the certificate and replaces an unusable one.

## Languages

- **Seven new languages.** Besides English and Polish, both apps are now available in German, French, Spanish, Italian, Portuguese (Brazil), Ukrainian and Czech. They follow the system language, and on Android 13 and later you can choose one for AirBridge alone in the system settings.
- **Calls.** Answering and declining calls from the Mac recognises the buttons of the phone app in these languages.
- **Numbers and units** follow the language as well, for example file sizes in Mo and Go in French.
- **English everywhere else.** On a Mac set to another language, some system prompts used to appear in Polish.

Corrections to the translations are welcome in [Issues](https://github.com/negativepl/airbridge/issues).

## Mac

- **Send to Phone in Finder.** Right-click files or folders in Finder and choose Send to Phone. Files go as they are, and each folder goes as one ZIP file. The island shows the packing, which can be stopped.
- **A sidebar that collapses to icons.** Use the button at the bottom of the sidebar or press `⌃⌘S`.
- **Gallery header.** The title and buttons were hard to read over dark photos. They now have the system background with a blur, as in Finder.

## Android

- **Reconnecting on its own.** AirBridge resumes the connection after the app is updated and after the phone restarts. Before, the Mac did not see the phone until you opened the app. If you disconnected on the phone or turned off Auto-connect in Settings, it waits until you open the app.

## Updating

Install 3.7.1 on both the Mac and the phone. If pairing failed before, open the pairing screen on the Mac and scan the new QR code from within AirBridge. Phones that are already paired need no action.

If Google Play Protect blocks the downloaded APK with "App blocked to protect your device", install it over ADB. The steps are in the [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
