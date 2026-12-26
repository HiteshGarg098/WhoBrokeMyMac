import AppKit
import Darwin
import WhoBrokeMyMacCore

/// Quitting apps, stopping processes and shutting down simulated phones. Everything here asks first.
extension AppModel {
    // MARK: Simulated phones

    private static let developerFolder = Simulators.developerFolder(xcode: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode"))
    func launcher(_ app: AppIdentity) -> ProcessKey? { snapshot?.apps.first { $0.app == app }?.processes.first { $0.name == "launchd_sim" }?.key }
    /// Xcode's two apps that show simulated phones. With neither open, there is no window to see.
    var phonesHaveWindows: Bool {
        ["com.apple.iphonesimulator", "com.apple.dt.Devices"].contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    // MARK: Quitting

    static func bundleID(_ app: AppIdentity) -> String { app.id == "Simulator" ? "com.apple.iphonesimulator" : app.id }
    static func isProtected(_ app: AppIdentity) -> Bool { app == .macOS || app.id == "com.apple.finder" || app.id == Guide.ownID }
    private static func running(_ app: AppIdentity) -> [NSRunningApplication] {
        isProtected(app) ? [] : NSRunningApplication.runningApplications(withBundleIdentifier: bundleID(app)).filter { $0.processIdentifier != getpid() }
    }
    func canQuit(_ app: AppIdentity) -> Bool { app.simulatedDevice == nil ? !Self.running(app).isEmpty : Self.developerFolder != nil && launcher(app) != nil }
    func canStop(_ r: ProcessRow) -> Bool { r.key != nil && r.intro.ifStopped != nil && drill.map(Self.isProtected) == false }

    func askToQuit(_ app: AppIdentity) { if canQuit(app) { ask = .quit(app) } }

    /// What the creature says while a question is being asked: who, on what scene, and what would be lost.
    var warning: (id: String, scene: Scene, says: String)? {
        switch ask {
        case .quit(let a) where a.simulatedDevice != nil: (a.id, .boss, "If you shut me down, the apps running on me close. My installed apps and saved data stay.")
        case .wait(let r): (r.id, r.intro.scene, "I may stay open for days. Until I close, your Mac won't sleep by itself.")
        case .quit(let a): (a.id, .boss, "If you quit me, all my windows close and anything running in them stops. I might not ask about unsaved work.")
        case .forceQuit(let a): (a.id, .boss, "If you force me to quit, I close at once. Anything you haven't saved is lost.")
        case .stop(let r): (r.id, r.intro.scene, "If you stop me, \(r.intro.ifStopped ?? "")")
        case .forceStop(let r): (r.id, r.intro.scene, "If you force me to stop, I end at once and can't save anything. Then \(r.intro.ifStopped ?? "")")
        case nil: nil
        }
    }

    func askToStop(_ r: ProcessRow) {
        let r = upToDate(r)
        guard canStop(r) else { return }
        if meeting?.id != r.id { meet(r) }
        ask = .stop(r)
    }

    /// Yes, from a button or Return. The second half of a double-click doesn't count, wherever it lands.
    func answerYes() { if asked.timeIntervalSinceNow < -0.6 { confirm() } }

    /// The person said yes.
    func confirm() {
        guard let ask else { return }
        self.ask = nil
        // It became another program while the question was on show, so the answer was about something else.
        if case .stop(let r) = ask, case let new = upToDate(r), new.path != r.path { return askToStop(new) }
        if case .forceStop(let r) = ask, case let new = upToDate(r), new.path != r.path { self.ask = canStop(new) ? .forceStop(new) : nil; return }
        switch ask {
        case .quit(let a): close(.app(a), force: false)
        case .stop(let r):
            // Stopping an app's main process is quitting the app, so do it the polite way.
            if let drill, r.intro.scene == .boss, canQuit(drill) { close(.app(drill), force: false) } else { close(.process(r), force: false) }
        case .forceStop(let r): close(.process(r), force: true)
        case .wait(let r): wait(for: r)
        case .forceQuit(let a): close(.app(a), force: true)
        }
    }

    func askToForce() {
        switch closing?.target {
        case .app(let a): ask = .forceQuit(a)
        case .process(let r): ask = .forceStop(r)
        case nil: break
        }
    }

    /// Quitting an app can bring it, or the next app, to the front. That isn't the person moving on.
    func causedSwitch(to id: String?) -> Bool {
        if let c = closing { if c.stage == .waiting { return true }; if case .app(let a) = c.target, let id, Self.bundleID(a) == id { return true } }
        return burst.map { $0.at.timeIntervalSinceNow > -2 } ?? false
    }

    func dismissClosing() { watching?.cancel(); closing = nil; arrange() }

    func close(_ target: Closing.Target, force: Bool) {
        watching?.cancel()
        closing = Closing(target: target)
        gain = nil; leaving = nil
        if case .app(let a) = target, let s = snapshot { leaving = (s.apps.first { $0.app == a }?.usage.memory ?? 0, s.total.memory) }
        if case .app(let a) = target, let device = a.simulatedDevice { return shutDown(a, device) }
        var apps: [NSRunningApplication] = []
        let accepted: Bool
        switch target {
        case .app(let a):
            apps = Self.running(a)
            accepted = apps.map { force ? $0.forceTerminate() : $0.terminate() }.contains(true)
        case .process(let r): accepted = r.key.map { ProcessControl.stop($0, force: force) } ?? false
        }
        func isGone() -> Bool {
            switch target {
            case .app: apps.allSatisfy { $0.isTerminated || kill($0.processIdentifier, 0) != 0 }
            case .process(let r): r.key.map { !ProcessControl.isRunning($0) } ?? true
            }
        }
        guard accepted || isGone() else { closing?.stage = .refused; return }
        watching = Task { [weak self] in
            let start = Date()
            var shown = force
            while !isGone() {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                // Still here after a second, so it may be asking about unsaved work. Bring that question into view.
                if !shown, Date().timeIntervalSince(start) > 1 { shown = true; for a in apps { a.activate() } }
                if Date().timeIntervalSince(start) > 5, closing?.stage == .waiting { closing?.stage = .stuck }
            }
            self?.finished(target)
        }
    }

    func shutDown(_ app: AppIdentity, _ device: String) {
        guard let folder = Self.developerFolder, let key = launcher(app) else { closing?.stage = .refused; return }
        watching = Task { [weak self] in
            async let accepted = Task.detached { Simulators.shutDown(device, developerFolder: folder) }.value
            let start = Date()
            while ProcessControl.isRunning(key), Date().timeIntervalSince(start) < 30 {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            guard let self, !Task.isCancelled else { return }
            if !ProcessControl.isRunning(key) { finished(.app(app)) } else { let ok = await accepted; if !Task.isCancelled { closing?.stage = ok == false ? .refused : .stuck } }
        }
    }

    func finished(_ target: Closing.Target) {
        closing = nil; ask = nil; meeting = nil; chosen = nil
        switch target {
        case .app(let a):
            burst = Burst(id: a.id, at: .now)
            if let leaving { gain = Gain(app: a, used: leaving.memory, before: leaving.total, at: now) }
            leaving = nil
            if growing?.app == a { growing = nil }
            snapshot?.apps.removeAll { $0.app == a }
            if drill == a { drill = nil; rows = [] }
        case .process(let r):
            burst = Burst(id: r.id, at: .now)
            for i in snapshot?.apps.indices ?? 0..<0 { snapshot?.apps[i].processes.removeAll { $0.key == r.key } }
        }
        arrange()
    }
}
