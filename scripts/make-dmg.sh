#!/bin/sh
# Makes build/WhoBrokeMyMac.dmg, the installer people download, from a fresh build of the app.
# Finder arranges the window, so it opens for a few seconds and macOS may ask to let Terminal control Finder.
# Once the app is signed with a Developer ID and notarised, remove the "macOS will block it" steps from the picture.
set -e
cd "$(dirname "$0")/.."
XCODE=/Applications/Xcode.app/Contents/Developer
if [ -z "$DEVELOPER_DIR" ] && [ -d "$XCODE" ]; then export DEVELOPER_DIR="$XCODE"; fi
NAME=WhoBrokeMyMac
OUT=build/$NAME.dmg
if [ -e "/Volumes/$NAME" ]; then echo "Eject the $NAME disk in Finder first."; exit 1; fi
scripts/build-app.sh
WORK=$(mktemp -d)
DEVICE=
trap 'if [ -n "$DEVICE" ]; then hdiutil detach "$DEVICE" -quiet -force || true; fi; rm -rf "$WORK"' EXIT
swift scripts/make-dmg-background.swift "$WORK"
mkdir -p "$WORK/disk/.background"
tiffutil -cathidpicheck "$WORK/1x.png" "$WORK/2x.png" -out "$WORK/disk/.background/background.tiff" 2>/dev/null
ditto "build/$NAME.app" "$WORK/disk/$NAME.app"
ditto "$WORK/Privacy & Security.inetloc" "$WORK/disk/Privacy & Security.inetloc"
ln -s /Applications "$WORK/disk/Applications"
hdiutil create -quiet -srcfolder "$WORK/disk" -volname "$NAME" -fs HFS+ -format UDRW "$WORK/draft.dmg"
DEVICE=$(hdiutil attach "$WORK/draft.dmg" -readwrite -noverify -noautoopen | awk 'NR==1{print $1}')
osascript <<A
with timeout of 60 seconds
tell application "Finder" to tell disk "$NAME"
  open
  delay 1
  tell container window
    set current view to icon view
    set toolbar visible to false
    set statusbar visible to false
    set bounds to {300, 140, 1100, 762}
  end tell
  tell icon view options of container window
    set arrangement to not arranged
    set icon size to 112
    set text size to 13
  end tell
  set background picture of icon view options of container window to file ".background:background.tiff"
  set position of item "$NAME.app" to {230, 176}
  set position of item "Applications" to {570, 176}
  set position of item "Privacy & Security.inetloc" to {698, 386}
  update without registering applications
  delay 2
  close
end tell
end timeout
A
sync
for i in 1 2 3 4 5; do [ -s "/Volumes/$NAME/.DS_Store" ] && break; sleep 1; done
[ -s "/Volumes/$NAME/.DS_Store" ] || { echo "Finder didn't save the window layout."; exit 1; }
rm -rf "/Volumes/$NAME/.fseventsd"
hdiutil detach "$DEVICE" -quiet
DEVICE=
rm -f "$OUT"
hdiutil convert "$WORK/draft.dmg" -quiet -format UDZO -imagekey zlib-level=9 -o "$OUT"
echo "Built $OUT"
