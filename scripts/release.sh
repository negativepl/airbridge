#!/bin/bash
#
# release.sh — Build both platforms and create a GitHub release
#
# Prerequisites:
#   - Version already bumped via bump-version.sh
#   - Changes committed and tagged (v1.2.3)
#   - gh CLI authenticated
#

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GRADLE="$ROOT/android/Airbridge/app/build.gradle.kts"

# Build logs and the app staging dir are created with mktemp below; initialize
# before the trap so the EXIT cleanup never references unset variables (set -u)
# and everything is removed on success, failure, and interruption alike.
BUILD_LOG=""
ANDROID_BUILD_LOG=""
APP_STAGE=""
MANIFEST=""
trap 'rm -f "$BUILD_LOG" "$ANDROID_BUILD_LOG" "$MANIFEST" "$MANIFEST.sig"; [ -n "$APP_STAGE" ] && rm -rf "$APP_STAGE"' EXIT

# Read version from gradle. VERSION may carry a pre-release suffix (e.g.
# "2.6.0-beta") — that drives the display string and tag; VERSION_BASE is the
# numeric part used for CFBundleVersion (which must stay purely numeric).
VERSION=$(grep 'versionName' "$GRADLE" | head -1 | sed 's/.*"\(.*\)".*/\1/')
VERSION_BASE="${VERSION%%-*}"
TAG="v$VERSION"

echo "=== Building AirBridge $TAG ==="
echo ""

# Check tag exists
if ! git tag -l "$TAG" | grep -q "$TAG"; then
    echo "Error: Tag $TAG not found. Run bump-version.sh first, commit, and tag."
    exit 1
fi

# Update-manifest changelog inputs — required up front so a missing file can
# never abort AFTER the GitHub release is already live.
RELEASE_NOTES_FILE="${RELEASE_NOTES_FILE:?Set RELEASE_NOTES_FILE (EN changelog, one bullet per line)}"
RELEASE_NOTES_PL_FILE="${RELEASE_NOTES_PL_FILE:?Set RELEASE_NOTES_PL_FILE (PL changelog, one bullet per line)}"
[ -f "$RELEASE_NOTES_FILE" ] || { echo "Error: RELEASE_NOTES_FILE not found: $RELEASE_NOTES_FILE"; exit 1; }
[ -f "$RELEASE_NOTES_PL_FILE" ] || { echo "Error: RELEASE_NOTES_PL_FILE not found: $RELEASE_NOTES_PL_FILE"; exit 1; }

# 1. Build macOS
echo "--- Building macOS ---"
cd "$ROOT/macos/Airbridge"
BUILD_LOG="$(mktemp -t airbridge-macos-build)"
if ! swift build -c release > "$BUILD_LOG" 2>&1; then
    echo "  macOS build FAILED — last 30 lines of $BUILD_LOG:"
    tail -30 "$BUILD_LOG"
    exit 1
fi
echo "  macOS build succeeded"
# `.build/release` is the symlink SwiftPM keeps pointing at the current
# products dir regardless of build system (the classic
# `.build/arm64-apple-macosx/release` layout, or `.build/out/Products/Release`
# under the Swift Build system that ships with Swift 6.4+). The hardcoded triple
# path shipped a stale 3.1.0 binary as 3.2.0.
MACOS_BIN="$ROOT/macos/Airbridge/.build/release/AirbridgeApp"
# Refuse a product older than any source file — a stale binary must never
# ship again. (Compared against sources, not the build log: an incremental
# build with nothing to do leaves the binary's mtime untouched.)
# The widget is a binary of its own, built from its own sources.
WIDGET_BIN="$ROOT/macos/Airbridge/.build/release/AirbridgeWidget"
check_fresh() {
    local BIN="$1" STALE
    shift
    STALE=$(find "$@" -newer "$BIN" -type f | head -1)
    if [ -n "$STALE" ]; then
        echo "Error: $BIN predates $STALE — stale product, aborting."
        exit 1
    fi
}
check_fresh "$MACOS_BIN" "$ROOT/macos/Airbridge/Package.swift" "$ROOT/macos/Airbridge/Sources" -not -path '*/Sources/AirbridgeWidget/*'
check_fresh "$WIDGET_BIN" "$ROOT/macos/Airbridge/Sources/AirbridgeWidget" "$ROOT/macos/Airbridge/Sources/BatteryWidgetUI"

# Build app bundle from scratch in a temp staging dir. The only user-visible
# copy lives in /Applications (synced below) — keeping the bundle out of
# ~/Applications avoids two AirBridge.app copies confusing Spotlight/the user.
APP_STAGE="$(mktemp -d -t airbridge-app)"
APP_BUNDLE="$APP_STAGE/AirBridge.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$MACOS_BIN" "$APP_BUNDLE/Contents/MacOS/AirbridgeApp"
cp "$ROOT/macos/Airbridge/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION_BASE" "$APP_BUNDLE/Contents/Info.plist"

# Copy SPM resources directly into Contents/Resources. We avoid SwiftPM's
# Bundle.module accessor (its generated fallback path is hardcoded to the
# developer's .build/ directory, which crashes on any other Mac). Code in
# AirbridgeApp uses AppResources.bundle = Bundle.main instead.
RES_SRC="$ROOT/macos/Airbridge/Sources/AirbridgeApp/Resources"
if [ ! -d "$RES_SRC" ]; then
    echo "  ERROR: Resources not found at $RES_SRC"
    exit 1
fi
cp -R "$RES_SRC"/* "$APP_BUNDLE/Contents/Resources/"

# Copy .lproj localization folders so AppKit shows system menu items in the
# user's language (requires CFBundleDevelopmentRegion + matching .lproj dirs).
for LPROJ in "$ROOT/macos/Airbridge/Resources"/*.lproj; do
    if [ -d "$LPROJ" ]; then
        cp -R "$LPROJ" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Sign with the stable self-signed identity (NOT ad-hoc) so the bundle's
# designated requirement is derived from the cert and stays constant across
# releases. That lets macOS TCC keep the Accessibility grant across app updates
# instead of dropping it every version (which ad-hoc's cdhash-based requirement
# did). First launch on a new Mac still needs right-click → Open (unidentified
# developer); updates afterwards are friction-free.
"$ROOT/scripts/setup-signing-cert.sh"
"$ROOT/scripts/embed-widget.sh" "$APP_BUNDLE" "$WIDGET_BIN"
echo "  App bundle staged: $APP_BUNDLE (signed: AirBridge Signing)"

# Sync the freshly built release into /Applications — the canonical install.
INSTALLED_APP="/Applications/AirBridge.app"
killall AirbridgeApp 2>/dev/null || true
sleep 0.3
rm -rf "$INSTALLED_APP"   # ditto merges into an existing tree; replace instead
ditto "$APP_BUNDLE" "$INSTALLED_APP"
echo "  Installed: $INSTALLED_APP"

# Create DMG with Applications symlink and compact window
DMG_PATH="$ROOT/AirBridge.dmg"
DMG_STAGE="$ROOT/.dmg-stage"
rm -rf "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/AirBridge.app"
ln -s /Applications "$DMG_STAGE/Applications"

# Set Finder window size and icon layout via .DS_Store
# Create a temporary read-write DMG first to set view options
DMG_RW="$ROOT/.dmg-rw.dmg"
rm -f "$DMG_RW"
hdiutil create -volname "AirBridge" -srcfolder "$DMG_STAGE" -ov -format UDRW "$DMG_RW" > /dev/null 2>&1
MOUNT_DIR=$(hdiutil attach "$DMG_RW" -readwrite -noverify -noautoopen 2>/dev/null | grep "/Volumes/AirBridge" | tail -1 | awk '{print $NF}')

if [ -n "$MOUNT_DIR" ]; then
    # Use AppleScript to set Finder view options
    osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "AirBridge"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {300, 200, 750, 470}
        set theViewOptions to icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 128
        set position of item "AirBridge.app" of container window to {110, 120}
        set position of item "Applications" of container window to {340, 120}
        close
    end tell
end tell
APPLESCRIPT
    sync
    hdiutil detach "$MOUNT_DIR" > /dev/null 2>&1
fi

hdiutil convert "$DMG_RW" -format UDZO -o "$DMG_PATH" > /dev/null 2>&1
rm -f "$DMG_RW"
rm -rf "$DMG_STAGE"
echo "  DMG: $DMG_PATH"

# Zip the staged bundle for the in-app updater (macOS side downloads this,
# not the DMG — no Finder chrome/Applications-symlink needed for a silent swap).
ZIP_PATH="$APP_STAGE/AirBridge-$VERSION.zip"
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
echo "  ZIP: $ZIP_PATH"

# 2. Build Android
echo "--- Building Android ---"
cd "$ROOT/android/Airbridge"
ANDROID_BUILD_LOG="$(mktemp -t airbridge-android-build)"
if ! ./gradlew assembleRelease > "$ANDROID_BUILD_LOG" 2>&1; then
    echo "  Android build FAILED — last 30 lines of $ANDROID_BUILD_LOG:"
    tail -30 "$ANDROID_BUILD_LOG"
    exit 1
fi
echo "  Android build succeeded"

APK_RELEASE="$ROOT/android/Airbridge/app/build/outputs/apk/release/app-release.apk"
APK_DEBUG="$ROOT/android/Airbridge/app/build/outputs/apk/debug/app-debug.apk"

# Use release APK if available, otherwise debug
if [ -f "$APK_RELEASE" ]; then
    APK_PATH="$APK_RELEASE"
else
    echo "  Release APK not found (needs signing), building debug..."
    if ! ./gradlew assembleDebug > "$ANDROID_BUILD_LOG" 2>&1; then
        echo "  Android debug build FAILED — last 30 lines of $ANDROID_BUILD_LOG:"
        tail -30 "$ANDROID_BUILD_LOG"
        exit 1
    fi
    APK_PATH="$APK_DEBUG"
fi

# Copy to root — a plain, stable name for the README's "latest" link, plus a
# versioned copy for the in-app updater manifest (which pins an exact URL per
# release rather than "latest").
cp "$APK_PATH" "$ROOT/AirBridge.apk"
cp "$APK_PATH" "$ROOT/AirBridge-$VERSION.apk"
echo "  APK: $ROOT/AirBridge.apk"

# 3. Create GitHub release
echo ""
echo "--- Creating GitHub Release $TAG ---"

# RELEASE_NOTES_FILE is required and validated up front, so curated notes are
# always used for the release body.
NOTES="$(cat "$RELEASE_NOTES_FILE")"

# The whole app is in beta (the "-beta" suffix in the tag/name and the README
# status badge say so). Publish as a full release — not a GitHub pre-release —
# so the newest, most reliable build is the one shown as "Latest".
gh release create "$TAG" \
    --title "AirBridge $TAG" \
    --notes "$NOTES" \
    --latest \
    "$ROOT/AirBridge.dmg#AirBridge.dmg" \
    "$ROOT/AirBridge.apk#AirBridge.apk" \
    "$ROOT/AirBridge-$VERSION.apk#AirBridge-$VERSION.apk" \
    "$ZIP_PATH#AirBridge-$VERSION.zip"

echo ""
echo "=== Release $TAG published ==="
echo "https://github.com/negativepl/airbridge/releases/tag/$TAG"

# --- Update manifest (in-app updater) ---
# SKIP_UPDATE_MANIFEST=1 while the update server is offline: the apps report
# the update check as unavailable, and an scp to a missing host would fail
# the script after the release is already live.
if [ "${SKIP_UPDATE_MANIFEST:-}" = "1" ]; then
    echo ""
    echo "--- Update manifest skipped (SKIP_UPDATE_MANIFEST=1) ---"
    exit 0
fi
echo ""
echo "--- Publishing update manifest ---"
UPDATES_SSH="root@178.104.224.23"
UPDATES_DIR="/data/airbridge-updates/airbridge"
UPDATE_KEY="$HOME/.airbridge/update-signing.pem"
# RELEASE_NOTES_FILE / RELEASE_NOTES_PL_FILE are validated up front (top of script).

APK_SHA=$(shasum -a 256 "$APK_PATH" | cut -d' ' -f1)
ZIP_SHA=$(shasum -a 256 "$ZIP_PATH" | cut -d' ' -f1)
APK_SIZE=$(stat -f%z "$APK_PATH")
ZIP_SIZE=$(stat -f%z "$ZIP_PATH")
VERSION_CODE=$(grep 'versionCode' "$GRADLE" | head -1 | grep -o '[0-9]*')
BASE_URL="https://github.com/negativepl/airbridge/releases/download/$TAG"

json_lines() {  # file with one bullet per line -> JSON string array items
    python3 -c 'import json,sys; print(",".join(json.dumps(l.strip()) for l in sys.stdin if l.strip()))' < "$1"
}
MANIFEST="$(mktemp -t airbridge-manifest)"
cat > "$MANIFEST" <<EOF
{"version":"$VERSION","versionCode":$VERSION_CODE,"publishedAt":"$(date +%Y-%m-%d)",
"android":{"url":"$BASE_URL/AirBridge-$VERSION.apk","sha256":"$APK_SHA","size":$APK_SIZE},
"macos":{"url":"$BASE_URL/AirBridge-$VERSION.zip","sha256":"$ZIP_SHA","size":$ZIP_SIZE},
"changelog":{"pl":[$(json_lines "$RELEASE_NOTES_PL_FILE")],"en":[$(json_lines "$RELEASE_NOTES_FILE")]}}
EOF
openssl pkeyutl -sign -inkey "$UPDATE_KEY" -rawin -in "$MANIFEST" | base64 > "$MANIFEST.sig"
scp "$MANIFEST" "$UPDATES_SSH:$UPDATES_DIR/manifest.json"
scp "$MANIFEST.sig" "$UPDATES_SSH:$UPDATES_DIR/manifest.json.sig"
echo "  Update manifest published"
