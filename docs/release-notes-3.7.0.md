AirBridge 3.7.0 focuses on the Mac app. The first setup is simpler, the island under the notch moves differently and can be adjusted to your taste, and the batteries of the phone and the devices connected to it are always in view, including in a new widget.

## Island

- **One spring instead of several.** Height and width used to have separate springs (0.26 s with a bounce of 0.18, and 0.24 s with a bounce of 0.1), and the island, text included, was scaled up from 62% of its height and 88% of its width. The shelf opened from the notch had yet another one: 0.3 s with a bounce of 0.1. Now a single spring drives every opening: 0.3 s with a bounce of 0.2. The notch widens first, then drops, the black clears into glass, and the content comes in last, once there is room for it. The text no longer stretches out of a squashed shape.
- **Closing is opening in reverse.** The content leaves first, the glass turns back to black, and the island returns to the notch. The Bézier curve (0.35, 0, 0.5, 0.95) and the duration, 0.22 s or 0.26 s for the shelf, are the same as in 3.6.0. What is new is that the motion can turn around: if a new file is offered or you press the shortcut while the island is closing, it opens again from exactly where it was. Before, you had to wait until it was gone.
- **A G2 gradient.** The fade from black to glass was made of two straight segments, from 100% to 62% and from 62% to 18% opacity, and a horizontal line was visible where they met. It is now one fifth-degree curve with continuous curvature (G2), like the island's rounded corners. It starts and ends without a kink, so the line is gone.
- **A narrower island.** By default it is now at most 360 pt wide instead of 560 pt, so it covers fewer icons and menus in the menu bar. Long file names in an offer wrap onto two lines.
- **Island settings.** Width from 360 to 560 pt, background (glass, dark glass or black) and display time of 3, 5 or 10 seconds.
- **Preview.** Ten situations, including an incoming file, a phone call and a failed transfer, on the real island with sample content.

## First setup on the Mac

- **Four redesigned steps:** what AirBridge does, how the connection works, permissions and pairing. The window has a fixed size that fits every step without scrolling, and at the end it grows smoothly into the main window.
- **Permissions show up right away.** AirBridge used to ask for a restart after you granted Accessibility, and did not notice Screen Recording being turned on in System Settings. A separate, fresh process now checks the state, so a new permission is usually recognised without restarting.
- **Fewer permission prompts.** macOS asks only when you grant a permission or use a feature that needs it. The Quick Drop shortcut no longer needs Accessibility.
- **A reason instead of a black screen.** If the Mac is not allowed to record its screen, the phone says so.
- **The Dock icon** is on by default. It can be hidden in Settings.

## Batteries and connected devices

- **Batteries widget** for the desktop and Notification Center, small and medium, with the phone and the devices connected to it.
- **Not only a watch.** The phone reports every connected Bluetooth device that shares its battery level. A watch is shown from the start, and you turn on the others in Settings. They then appear in the menu, on Home and in the widget. You can also set what each device is: a watch, headphones, a speaker, a game controller, a keyboard, a mouse or a car.

## Home, photos, files and screen

- **New Home.** Send a file, ring the phone, take a photo or scan a document with one click, with the latest photos, batteries and phone storage below. The separate Send tab was no longer needed and is gone.
- **Photos open without jumps.** When the sharp version of a photo arrived during the animation, two photos were visible at once for a moment. It now appears only once the photo has come to rest.
- **Gallery toolbar icons** change with the system's Blur Replace effect instead of shrinking first.
- **New default folder.** Received files go to `~/AirBridge` instead of `~/Downloads/AirBridge`, because macOS asks separately for access to Downloads. Files received earlier stay where they are, and a folder chosen in Settings does not change.
- **No overwriting.** A file whose name is already taken in the folder for received files gets a number, such as (2). It used to replace the earlier one.
- **One sound per batch.** Ten photos from the phone play one sound after the last one, not ten in a row.
- **HEVC for screen sharing.** It is now the default codec in all three modes instead of H.264, also after an update. It is more efficient, so it keeps more detail at a low bitrate. H.264 can be restored for each mode. A phone without a hardware HEVC encoder sends its screen in H.264 on its own.
- **A Stop button on the Mac.** While the phone shows the Mac's screen or serves as a second display, the Start button turns into Stop. Before, sharing could be ended only on the phone. Disconnect now also ends sharing in both directions; until now the picture kept being sent.
- **Disconnect keeps the phone disconnected.** Before, the phone reconnected on its own within a moment, so the button seemed to do nothing. Now it stays disconnected until you choose Reconnect on Home or in the menu bar.

## Clipboard and notifications

- **Paste from the phone.** Copy text on the phone, press `⌃⌥⌘V` on the Mac, and the text appears at the cursor. The Mac needs the Accessibility permission for this. Without it the text is only copied, ready for `⌘V`. The phone has to be unlocked and allow AirBridge to display over other apps. The shortcut can be changed in Settings.
- **Text shared from Android** to AirBridge goes straight to the connected Mac, without an extra confirmation.
- **The list of notification apps** shows icons from the phone, each one from that app's next notification on. Turning one app on or off no longer refreshes the whole Settings page.

## Fixes

- **First copy after receiving text.** The Mac skipped the next clipboard change instead of only its own. The first text copied after receiving something from the phone was therefore not sent and not saved in the history.
- **A new offer right after a rejected one.** After you rejected a file, the island always closed after 2 seconds and cleared the file name 0.8 seconds later, even if another file had been offered in the meantime. The new offer then disappeared or lost its name.
- **Several files received at once.** The speed and remaining time of the next file were calculated from the start of the previous one. Each received file now has its own measurement.
- **Interrupted transfers.** In some cases, for example when the phone disconnected, an unfinished file stayed on the island as being received, and a damaged one was shown as received. The island now closes instead.
- Headphone handoff is no longer marked as beta.
- **Picture after a reconnect.** After a brief loss of Wi-Fi, the old connection closed up to 30 seconds late and ended the new screen sharing session. Now each connection ends only its own.

## Updating

Update both apps to 3.7.0. The list of connected devices, pasting from the phone, the message about missing screen recording access and the phone's automatic switch to H.264 need the new version on both sides.

If Google Play Protect blocks the downloaded APK with "App blocked to protect your device", install it over ADB. The steps are in the [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
