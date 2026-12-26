#!/bin/sh
# Builds build/Loadlings.app, signed for this Mac only.
set -e
cd "$(dirname "$0")/.."
# The standalone command line tools can crash while compiling this, so use Xcode when it is installed.
XCODE=/Applications/Xcode.app/Contents/Developer
if [ -z "$DEVELOPER_DIR" ] && [ -d "$XCODE" ]; then export DEVELOPER_DIR="$XCODE"; fi
swift build -c release --product LoadlingsApp
APP=build/Loadlings.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/LoadlingsApp" "$APP/Contents/MacOS/Loadlings"
cp -R Resources/Fonts "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.loadlings.notch</string>
<key>CFBundleName</key><string>Loadlings</string>
<key>CFBundleExecutable</key><string>Loadlings</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>ATSApplicationFontsPath</key><string>Fonts</string>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "Built $APP"
