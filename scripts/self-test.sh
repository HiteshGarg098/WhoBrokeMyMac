#!/bin/sh
# Opens the real window, walks through every state and saves pictures: scripts/self-test.sh FOLDER [--virtual-notch]
# Quitting is tried only on two throwaway apps built here, never on yours.
set -e
OUT=$(mkdir -p "$1" && cd "$1" && pwd); shift
cd "$(dirname "$0")/.."
for NAME in Polite Stubborn; do
  A="$OUT/$NAME.app/Contents"; mkdir -p "$A/MacOS"
  cat > "$OUT/$NAME.swift" <<S
import AppKit
final class D: NSObject, NSApplicationDelegate {
    let child = Process()
    func applicationDidFinishLaunching(_ n: Notification) {
        child.executableURL = URL(fileURLWithPath: "/bin/zsh")
        child.arguments = ["-c", "$NAME" == "Polite" ? "while :; do :; done" : "trap '' TERM; while :; do sleep 0.2; done"]
        try? child.run()
    }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        if "$NAME" == "Stubborn" { return .terminateCancel }
        kill(child.processIdentifier, SIGKILL); return .terminateNow
    }
}
let d = D(); NSApplication.shared.delegate = d; NSApp.setActivationPolicy(.accessory); NSApp.run()
S
  swiftc "$OUT/$NAME.swift" -o "$A/MacOS/$NAME"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.loadlings.test.%s</string><key>CFBundleName</key><string>%s</string><key>CFBundleExecutable</key><string>%s</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' "$NAME" "$NAME" "$NAME" > "$A/Info.plist"
done
exec build/Loadlings.app/Contents/MacOS/Loadlings --self-test "$OUT" "$@"
