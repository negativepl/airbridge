AirBridge 3.8.0 shows deliveries and rides from the phone in the Mac's menu bar, makes Messages much faster, lets you select several photos in Gallery and copy text from them, and calms the motion of the island. It also fixes a long list of errors in Files and Messages.

## Live Activities

- **Deliveries and rides in the Mac's menu bar.** When an app on the phone shows an Android Live Update, such as a food delivery, the Mac shows it as a native Live Activity: the app's icon and "4 min" in the menu bar, and the title, details and progress when you click it. It follows the phone and disappears when the phone's does.
- **Stopwatch and timer.** The phone's Clock app works too. On Android 17 its time runs live in the menu bar.
- **When one starts,** the island shows it for a few seconds.
- **Requirements.** Android 16 QPR1 or newer on the phone. Live Activities in the menu bar need macOS 27.3; on earlier versions the AirBridge menu lists them instead. You can turn this off in Settings, for all apps or for each one.
- **Tested on stock Android only** (Pixel 11 Pro). Phones from other makers may not work, in particular Samsung, which has its own version of this feature.

## Messages

- **The list loads much faster.** To build the list, the phone asked its SMS database about every conversation separately, around 90 queries per page, and the list took 2 to 5 seconds to appear. It now counts everything in one pass and remembers contact names. On a Pixel 11 Pro with about 6,000 messages, the queries take about 0.2 seconds.
- **New messages appear on their own.** The phone tells the Mac when a message arrives, is sent, read or deleted.
- **Search covers every message on the phone.** Before, it looked only at contact names, numbers and the latest message of the conversations already loaded.
- **Failed messages are marked.** A reply was treated as sent even when the phone had no signal. It now shows the reason, and you can send it again.
- **Your place is kept.** After a short disconnection, the same conversation and the reply you were writing come back.
- **SMS access.** If the phone does not allow AirBridge to read messages, the Mac now says so instead of waiting for an answer.
- **Less work in the background.** The Mac asks for messages only while Messages is on screen, not on every reconnection.

## Gallery

- **Select several photos.** Use `⌘`-click, `⇧`-click or the arrow keys, as in Finder, then download or delete the photos together. Photos being deleted fade at once, and the header shows how many are left.
- **Text in photos.** Select and copy text in an open photo, also after turning it. Recognition runs on the Mac.
- **Open in Preview.** The button fetches the original from the phone and opens it in Preview, for example to mark it up.

## Files

- **Portrait photos have upright thumbnails.** They used to lie on their side.
- **The right folder stays open.** A late answer from the phone could replace the folder you had opened in the meantime.
- **Your place is kept.** After a short disconnection, the same folder comes back, together with the Back and Forward history.
- **Previews and downloads no longer get mixed up.** Files were recognised by name, so two files with the same name could be confused, and a preview closed too early ended up among the received files. Each request now has its own identifier.
- **Deleting several files** removes them from the list together, without reloading the folder after each one.
- **Refreshing a long folder** keeps everything already loaded instead of jumping back to the start.
- **Folders dropped on Files** are sent as one ZIP file each, as from Finder.
- **Selecting in icon view** works as in Gallery, and Delete removes the selected files after you confirm.
- **No more blinking.** The horizontal scroll bar no longer flickers while the sidebar slides in or out.

## Island

- **No bounce at the end.** The opening spring now takes 0.22 s with a bounce of 0, instead of 0.3 s with a bounce of 0.2. The island starts moving sooner and settles without overshooting. Changes between states no longer bounce either.
- **Dropped files fly into place.** A file moves from where you let it go to its place on the shelf or in the basket, with its thumbnail from the start. A removed file dissolves into dust.
- **Steadier icons.** After a transfer, the checkmark appeared oversized and then shrank. It now grows in where the arrow was and is never larger than its final size. Other icons on the island no longer bounce.
- **No more flash.** The green or red light after a transfer used to flare up and drop at once. It now rises gently, brightens a little once, and stays until the island closes.
- **A steady width.** The island keeps the same width from waiting to the result, so the progress ring and the file name stay in place. "100%" also fits on one line.
- **The island waits for you.** It no longer closes while the pointer is on it.
- **Links can wait on the island.** In Settings, set "Open links from phone in" to "Don't open, show on the island". A link shared from the phone then waits there with a Copy button, and the Mac's clipboard stays unchanged until you click it.
- **Tabs change only with their buttons.** Moving the pointer over one half of the notch used to switch between files and the clipboard by accident.

## Mac

- **The menu bar menu keeps up with the pointer.** The highlight trailed behind because the island listened to every mouse movement in the system, which left the app's own windows with only about one movement in five. The island now reacts only to the area around the notch. The menu also closes after you choose an item.
- **Recent files on Home.** The last three files sent or received, one click away. Phone storage moved to the info button.
- **The system sidebar is back.** The sidebar that collapses to icons, added in 3.7.1, is gone. The button at the top or `⌃⌘S` now hides the whole sidebar, as in other Mac apps.
- **Keyboard.** `⌘R` refreshes Files, Gallery and Messages, `⌘,` opens Settings, and shortcuts such as `⌘A` work as soon as you switch tabs.
- **VoiceOver** has more descriptions, including the dates of photos.

## Android

- **Photos from the Mac open smoothly.** The thumbnail fills the screen at once and the sharp version takes its place, without a separate loading screen.

## Updating

Update both apps to 3.8.0. Live Activities, links waiting on the island and most changes in Messages and Files need the new version on both sides. Paired phones stay paired.

If Google Play Protect blocks the downloaded APK with "App blocked to protect your device", install it over ADB. The steps are in the [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
