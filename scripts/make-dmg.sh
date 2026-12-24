#!/bin/bash
# make-dmg.sh <AirBridge.app> <output.dmg> — disk image with the app next to a
# shortcut to Applications, in a window sized to fit them.
set -euo pipefail

APP="${1:?Usage: make-dmg.sh <AirBridge.app> <output.dmg>}"
OUT="${2:?Usage: make-dmg.sh <AirBridge.app> <output.dmg>}"

# Window and icon centres, in points. The icons sit the same distance from the
# middle, and icon plus name sit in the middle of what the title bar leaves.
WIDTH=520
HEIGHT=320
ICON=128
APP_X=140
APPLICATIONS_X=$((WIDTH - APP_X))
ICON_Y=126

DEVICE=""
WORK="$(mktemp -d -t airbridge-dmg)"
# Finder finds a disk by its name, and another AirBridge image may be open: the
# image gets its real name at the end.
VOLUME="AirBridge-$$"
MOUNT="/Volumes/$VOLUME"
cleanup() {
    [ -n "$DEVICE" ] && hdiutil detach "$DEVICE" -force >/dev/null 2>&1 || true
    rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/stage"
ditto "$APP" "$WORK/stage/AirBridge.app"
ln -s /Applications "$WORK/stage/Applications"

# The layout is Finder's own .DS_Store, so Finder writes it on a writable copy.
hdiutil create -volname "$VOLUME" -srcfolder "$WORK/stage" -format UDRW "$WORK/rw.dmg" >/dev/null 2>&1
DEVICE="$(hdiutil attach "$WORK/rw.dmg" -readwrite -noverify -noautoopen 2>/dev/null | awk '/^\/dev\//{print $1; exit}')"

osascript >/dev/null <<APPLESCRIPT
tell application "Finder"
    tell disk "$VOLUME"
        open
        set theWindow to container window
        set current view of theWindow to icon view
        set toolbar visible of theWindow to false
        set statusbar visible of theWindow to false
        -- On for some people; it would cover the names under the icons.
        set pathbar visible of theWindow to false
        set bounds of theWindow to {300, 200, 300 + $WIDTH, 200 + $HEIGHT}
        set theViewOptions to icon view options of theWindow
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to $ICON
        set position of item "AirBridge.app" to {$APP_X, $ICON_Y}
        set position of item "Applications" to {$APPLICATIONS_X, $ICON_Y}
        delay 1
        close
    end tell
end tell
APPLESCRIPT
sync
diskutil rename "$MOUNT" "AirBridge" >/dev/null
hdiutil detach "$DEVICE" >/dev/null 2>&1
DEVICE=""

rm -f "$OUT"
hdiutil convert "$WORK/rw.dmg" -format UDZO -o "$OUT" >/dev/null 2>&1
hdiutil verify "$OUT" >/dev/null 2>&1
