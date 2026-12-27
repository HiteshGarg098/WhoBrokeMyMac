#!/bin/sh
# Opens the real window, walks through every state and saves pictures: scripts/self-test.sh FOLDER [--virtual-notch]
# With --quit-test after FOLDER it checks only quitting, behind the desktop, so you can carry on using the Mac.
# Needs scripts/build-app.sh --testing first. Quitting is tried only on three throwaway apps built here, never on yours.
set -e
TEST=--self-test; [ "$2" != --quit-test ] || TEST=--quit-test
OUT=$(mkdir -p "$1" && cd "$1" && pwd); shift
cd "$(dirname "$0")/.."
for NAME in Polite Stubborn Unsaved Phoenix; do
  A="$OUT/$NAME.app/Contents"; mkdir -p "$A/MacOS"
  cat > "$OUT/$NAME.swift" <<S
import AppKit
final class D: NSObject, NSApplicationDelegate {
    let child = Process()
    var ballast: [UInt8] = []
    func applicationDidFinishLaunching(_ n: Notification) {
        child.executableURL = URL(fileURLWithPath: "/bin/zsh")
        child.arguments = ["-c", "$NAME" == "Polite" ? "while kill -0 \$PPID; do :; done" : "trap '' TERM HUP; while kill -0 \$PPID; do sleep 0.2; done"]
        // Starts its helper again whenever it stops, as many apps do.
        if "$NAME" == "Phoenix" { child.executableURL = URL(fileURLWithPath: "/bin/sleep"); child.arguments = ["987"]; child.terminationHandler = { _ in Thread.sleep(forTimeInterval: 1); let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["987"]; try? p.run() } }
        try? child.run()
        // Something to give back when it quits.
        if "$NAME" == "Polite" { ballast = [UInt8](repeating: 0, count: 400 << 20); for i in stride(from: 0, to: ballast.count, by: 16) { ballast[i] = UInt8.random(in: 1...255) } }
    }
    var asked = 0
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        if "$NAME" == "Stubborn" { return .terminateCancel }
        if "$NAME" == "Unsaved" {
            // A real save question, answered by itself: Cancel after 6 seconds, then Don't Save after 2.
            asked += 1
            let a = NSAlert(), first = asked == 1
            a.messageText = "WhoBrokeMyMac test: save your changes?"; a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Don't Save")
            let t = Timer(timeInterval: first ? 6 : 2, repeats: false) { _ in MainActor.assumeIsolated { NSApp.stopModal(withCode: first ? .alertFirstButtonReturn : .alertSecondButtonReturn) } }
            RunLoop.main.add(t, forMode: .common)
            if a.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        kill(child.processIdentifier, SIGKILL); return .terminateNow
    }
}
let d = D(); NSApplication.shared.delegate = d; NSApp.setActivationPolicy("$NAME" == "Unsaved" ? .regular : .accessory); NSApp.run()
S
  swiftc -O "$OUT/$NAME.swift" -o "$A/MacOS/$NAME"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.whobrokemymac.test.%s</string><key>CFBundleName</key><string>%s</string><key>CFBundleExecutable</key><string>%s</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' "$NAME" "$NAME" "$NAME" > "$A/Info.plist"
done
# A long job for the Keep awake page to list.
sleep 200 & JOB=$!
trap 'kill $JOB 2>/dev/null || true' EXIT
CODE=0
build/testing/WhoBrokeMyMac.app/Contents/MacOS/WhoBrokeMyMac $TEST "$OUT" "$@" || CODE=$?
# An interrupted run can leave the throwaway apps open. Their helpers end with them.
pkill -9 -f "$OUT/(Polite|Stubborn|Unsaved|Phoenix).app/Contents/MacOS/" || true
pkill -f '^/bin/sleep 987$' || true
exit $CODE
