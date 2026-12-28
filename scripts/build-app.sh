#!/bin/sh
# Builds build/WhoBrokeMyMac.app, signed for this Mac only.
# --testing builds build/testing/WhoBrokeMyMac.app instead, which also has the options scripts/self-test.sh needs.
# To sign for other people, set SIGN_ID to a "Developer ID Application" identity. Apple must then notarise the app.
set -e
cd "$(dirname "$0")/.."
# The standalone command line tools can crash while compiling this, so use Xcode when it is installed.
XCODE=/Applications/Xcode.app/Contents/Developer
if [ -z "$DEVELOPER_DIR" ] && [ -d "$XCODE" ]; then export DEVELOPER_DIR="$XCODE"; fi
APP=build/WhoBrokeMyMac.app
set -- "$1"
if [ "$1" = --testing ]; then
  APP=build/testing/WhoBrokeMyMac.app
  set -- --scratch-path .build/testing -Xswiftc -DTESTING
else set --; fi
swift build -c release --product WhoBrokeMyMacApp "$@"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release "$@" --show-bin-path)/WhoBrokeMyMacApp" "$APP/Contents/MacOS/WhoBrokeMyMac"
cp -R Resources/Fonts Resources/AppIcon.icns LICENSE "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.whobrokemymac.notch</string>
<key>CFBundleName</key><string>WhoBrokeMyMac</string>
<key>CFBundleExecutable</key><string>WhoBrokeMyMac</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>ATSApplicationFontsPath</key><string>Fonts</string>
</dict></plist>
P
# The hardened runtime keeps other programs from loading code into the app.
if [ -n "$SIGN_ID" ]; then codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else codesign --force --options runtime --sign - "$APP"; fi
echo "Built $APP"
