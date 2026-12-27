import Foundation

/// Opens the app again once this copy has gone, so two never compete for the notch and the shortcut.
enum Relaunch {
    /// Waits up to 10 seconds. The path is passed as an argument, so nothing in it is read as a command.
    static func helper(waitingFor pid: pid_t, app: String, open: String = "/usr/bin/open") -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while kill -0 \"$1\" 2>/dev/null; do n=$((n+1)); [ $n -lt 100 ] || exit 1; sleep 0.1; done; exec \"$3\" -n \"$2\"", "relaunch", String(pid), app, open]
        return p
    }
}
