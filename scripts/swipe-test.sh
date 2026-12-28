#!/bin/sh
# Checks that swiping to a full-screen app leaves the open panel behind, with no flicker: scripts/swipe-test.sh FOLDER
# Needs scripts/build-app.sh --testing first. The screen switches back and forth for about 20 seconds. Leave the Mac alone.
set -e
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")/.."
cat > "$OUT/standin.swift" <<'S'
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.regular)
let full = Bundle.main.bundleIdentifier!.hasSuffix("Full")
let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 420, height: 260), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
w.title = "WhoBrokeMyMac test"; w.backgroundColor = full ? .systemTeal : .systemGray; w.isReleasedWhenClosed = false
if full { w.collectionBehavior = .fullScreenPrimary }
w.makeKeyAndOrderFront(nil); app.activate()
if full { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { w.toggleFullScreen(nil) } }
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }
app.run()
S
for N in Full Small; do
  A="$OUT/$N.app/Contents"; mkdir -p "$A/MacOS"
  [ $N = Full ] && swiftc "$OUT/standin.swift" -o "$A/MacOS/$N" || cp "$OUT/Full.app/Contents/MacOS/Full" "$A/MacOS/$N"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.whobrokemymac.test.%s</string><key>CFBundleName</key><string>%s</string><key>CFBundleExecutable</key><string>%s</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' $N $N $N > "$A/Info.plist"
done
trap 'pkill -f "$OUT/Full.app/Contents/MacOS/Full" 2>/dev/null; pkill -f "$OUT/Small.app/Contents/MacOS/Small" 2>/dev/null; true' EXIT
open "$OUT/Small.app"; sleep 1; open "$OUT/Full.app"; sleep 3
CODE=0; build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --swipe-test "$OUT" || CODE=$?
exit $CODE
