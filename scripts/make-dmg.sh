#!/bin/sh
# Packs build/Liqviz.app into build/Liqviz-<version>.dmg: the app beside an Applications shortcut, to drag across.
# Run scripts/build-app.sh first.
set -e
cd "$(dirname "$0")/.."
APP=build/Liqviz.app
[ -d "$APP" ] || { echo "error: $APP not found; run scripts/build-app.sh first"; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG=build/Liqviz-$VERSION.dmg
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "Liqviz $VERSION" -srcfolder "$STAGE" -fs APFS -format ULFO "$DMG"
echo "made $PWD/$DMG ($(du -h "$DMG" | cut -f1))"
