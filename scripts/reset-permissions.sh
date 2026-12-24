#!/bin/bash
# reset-permissions.sh — Reset AirBridge's macOS privacy permissions.
#
# Use this to test the onboarding / permissions flow from a clean slate. It
# resets what tccutil covers: Screen Recording, control of the Mac
# (Accessibility, "System & App Protection Override" since macOS 27.3) and
# Bluetooth. Notifications and Local Network are kept elsewhere and have no
# command; the script prints where to reset them by hand.
#
# Optional: pass --android to also wipe the Android app's data (clears pairing
# keys + its accessibility grant) on every connected device.
set -euo pipefail

BUNDLE_ID="com.airbridge.macos"

echo "--- quitting AirBridge ---"
killall AirbridgeApp 2>/dev/null || true
sleep 0.3

echo "--- resetting all TCC permissions for $BUNDLE_ID ---"
# tccutil works without sudo for the current user.
tccutil reset All "$BUNDLE_ID"

if [ "${1:-}" = "--android" ]; then
    echo "--- clearing Android app data on connected devices ---"
    for DEV in $(adb devices | awk 'NR>1 && $2=="device" {print $1}'); do
        echo "  $DEV"
        adb -s "$DEV" shell pm clear com.airbridge || true
    done
fi

cat <<'NOTE'
✓ Done. Two permissions can only be reset by hand in System Settings:
  Notifications:  Notifications > AirBridge > Reset Notifications…
  Local Network:  Privacy & Security > Local Network > AirBridge > minus button
Relaunch AirBridge to test the flow.
NOTE
