#!/bin/sh
# Checks sharing the notch with another notch app: scripts/share-test.sh FOLDER [PROGRAM]
# PROGRAM is a real notch app's program file, such as Atoll.app/Contents/MacOS/Atoll. Without it, a stand-in is built.
# Needs scripts/build-app.sh --testing first. Takes about 40 seconds and shows in the notch, but never moves the pointer.
# Stay on the desktop: it stops with code 3 if a full-screen app comes up, because the menu bar is then hidden.
set -e
OUT=$(mkdir -p "$1" && cd "$1" && pwd); OTHER=$2
cd "$(dirname "$0")/.."
if [ -z "$OTHER" ]; then
  A="$OUT/Neighbour.app/Contents"; mkdir -p "$A/MacOS"; OTHER="$A/MacOS/Neighbour"
  cat > "$OUT/Neighbour.swift" <<'S'
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
// The same size and level as Atoll's.
let s = NSScreen.screens[0].frame
let w = NSPanel(contentRect: NSRect(x: s.midX - 320, y: s.maxY - 218, width: 640, height: 222), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
w.isOpaque = false; w.backgroundColor = .clear; w.hidesOnDeactivate = false
w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
let v = NSView(frame: NSRect(x: 215, y: 185, width: 210, height: 37)); v.wantsLayer = true; v.layer?.backgroundColor = NSColor.black.cgColor
w.contentView!.addSubview(v)
w.setFrame(NSRect(x: s.midX - 320, y: s.maxY - 218, width: 640, height: 222), display: true); w.orderFrontRegardless()
app.run()
S
  swiftc "$OUT/Neighbour.swift" -o "$OTHER"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.whobrokemymac.test.Neighbour</string><key>CFBundleName</key><string>Neighbour</string><key>CFBundleExecutable</key><string>Neighbour</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' > "$A/Info.plist"
fi
"$OTHER" > "$OUT/other.log" 2>&1 & PID=$!
trap 'kill $PID $US 2>/dev/null || true' EXIT
build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac --share-test "$OUT" --log > "$OUT/result.txt" 2>&1 & US=$!
N=0
while kill -0 $US 2>/dev/null; do
  if grep -q READY "$OUT/result.txt"; then kill $PID 2>/dev/null || true; fi
  N=$((N + 1)); [ $N -lt 90 ] || { echo "took too long"; break; }
  sleep 1
done
CODE=0; kill $US 2>/dev/null && CODE=1; wait $US || CODE=$?
cat "$OUT/result.txt"
exit $CODE
