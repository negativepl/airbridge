#!/bin/bash
# embed-widget.sh <AirBridge.app> <AirbridgeWidget binary>
#
# Wraps the widget's binary into the app's PlugIns/AirbridgeWidget.appex and
# signs both. SwiftPM builds no app extensions, so the bundle is made here.
#
# The extension is signed on its own, with its sandbox entitlements, and the
# app after it WITHOUT --deep: --deep would sign the extension again and drop
# them, and macOS does not load a widget without a sandbox.
set -euo pipefail

APP="$1"
BINARY="$2"
RES="$(cd "$(dirname "$0")/.." && pwd)/macos/Airbridge/Resources"
APPEX="$APP/Contents/PlugIns/AirbridgeWidget.appex"
IDENTITY="AirBridge Signing"

rm -rf "$APPEX"
mkdir -p "$APPEX/Contents/MacOS"
cp "$BINARY" "$APPEX/Contents/MacOS/AirbridgeWidget"
cp "$RES/Widget-Info.plist" "$APPEX/Contents/Info.plist"
# An extension carries the version of its app.
for KEY in CFBundleShortVersionString CFBundleVersion; do
    plutil -replace "$KEY" -string "$(plutil -extract "$KEY" raw "$APP/Contents/Info.plist")" "$APPEX/Contents/Info.plist"
done

# SwiftPM leaves string catalogs alone. The app and the widget each look for
# translations in their own bundle.
for BUNDLE in "$APP" "$APPEX"; do
    mkdir -p "$BUNDLE/Contents/Resources"
    xcrun xcstringstool compile "$RES/Localizable.xcstrings" --output-directory "$BUNDLE/Contents/Resources"
done

codesign --force --sign "$IDENTITY" --entitlements "$RES/Widget.entitlements" "$APPEX"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
