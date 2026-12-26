#!/bin/bash
# update-strings.sh
#
# Brings Localizable.xcstrings in line with the Mac app's source: adds new
# texts, drops the ones no longer used and keeps every translation. Run it
# after changing a text; StringCatalogTests then names what lacks a translation.
set -euo pipefail

MAC="$(cd "$(dirname "$0")/.." && pwd)/macos/Airbridge"
OUT="$(mktemp -d -t airbridge-strings)"
trap 'rm -rf "$OUT"' EXIT

# The compiler lists the texts, since only it knows which values in them are
# numbers. A build from scratch, so that every file is listed.
mkdir "$OUT/strings"
swift build --package-path "$MAC" --scratch-path "$OUT/build" \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT/strings"
ARGS=()
for FILE in "$OUT"/strings/*.stringsdata; do ARGS+=(--stringsdata "$FILE"); done
xcrun xcstringstool sync "$MAC/Resources/Localizable.xcstrings" "${ARGS[@]}"
