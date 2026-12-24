Test build for phones on which pairing fails, as confirmed on Android 10 and 12. If AirBridge already works for you, wait for 3.7.1.

This build contains the Android app only. On the Mac, use [AirBridge 3.7.0](https://github.com/negativepl/airbridge/releases/tag/v3.7.0).

## Fixed

- **Pairing on older Android versions.** AirBridge relied on an encryption key type that Android 10 and 12 do not provide, so the phone never sent its pairing request to the Mac. The app now includes its own implementation and no longer depends on the Android version.
- **Pairing result.** The phone reports a successful pairing only after the Mac has confirmed it. If pairing fails, the phone states the reason and offers to scan again.
- **Permissions on Android 12 and earlier.** The setup screen showed permissions as granted without asking for them.
- **Files and photos on Android 10.** Receiving and browsing files, listing photos and deleting them from the Mac now work.
- **Screen sharing.** Removed a video setting that older video encoders and decoders can reject.
- **Reconnecting on its own.** AirBridge resumes the connection after the app is updated and after the phone restarts.

## How to test

1. Install the APK over the current version. Your settings are kept.
2. On the Mac, open the pairing screen to display a new QR code.
3. On the phone, scan the code from within AirBridge.

If pairing still fails, please report the message shown on the phone, the phone model and the Android version.
