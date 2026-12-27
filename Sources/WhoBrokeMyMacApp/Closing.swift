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
    func canQuit(_ app: AppIdentity) -> Bool { app.id == Guide.ownID || (app.simulatedDevice == nil ? !Self.running(app).isEmpty : Self.developerFolder != nil && launcher(app) != nil) }
    func canStop(_ r: ProcessRow) -> Bool { r.key != nil && r.intro.ifStopped != nil && drill.map(Self.isProtected) == false }

    func askToQuit(_ app: AppIdentity) { if canQuit(app) { phoneTest = tests(on: app); ask = .quit(app) } }

    /// Xcode's tests on this phone, if any are running.
    func tests(on app: AppIdentity) -> PhoneTest? {
        guard let device = app.simulatedDevice, let snapshot else { return nil }
        return PhoneTest.find(on: device, named: app.name, phones: snapshot.apps.map(\.app).filter { $0.simulatedDevice != nil }.map(\.name), in: snapshot)
    }
    static func sentence(_ t: PhoneTest, on phone: String) -> String { "Xcode is running \(t.project.map { possessive($0) + " " } ?? "")tests on \(phone)." }

    /// What the creature says while a question is being asked: who, on what scene, and what would be lost.
    var warning: (id: String, scene: Scene, says: String)? {
        switch ask {
        case .quit(let a) where a.simulatedDevice != nil && phoneTest != nil:
            (a.id, .boss, Self.sentence(phoneTest!, on: "me") + " If you shut me down, you interrupt them, and Xcode may turn me back on.")
        case .quit(let a) where a.simulatedDevice != nil: (a.id, .boss, "If you shut me down, the apps running on me close. My installed apps and saved data stay.")
        case .wait(let r): (r.id, r.intro.scene, "I may stay open for days. Until I close, your Mac won't sleep by itself.")
        case .quit(let a) where a.id == Guide.ownID: (a.id, .beat, "If you quit me, I stop watching your Mac" + (awake.isOn ? " and stop keeping it awake." : ". Open me again whenever you like."))
        case .quit(let a): (a.id, .boss, "If you quit me, all my windows close and anything running in them stops. I might not ask about unsaved work.")
        case .forceQuit(let a): (a.id, .boss, "If you force me to quit, I close at once. Anything you haven't saved is lost.")
        case .stop(let r): (r.id, r.intro.scene, "If you stop me, \(r.intro.ifStopped ?? "")")
        case .forceStop(let r): (r.id, r.intro.scene, "If you force me to stop, I end at once and can't save anything. Then \(r.intro.ifStopped ?? "")")
        case nil: nil
        }
    }

    func askToStop(_ r: ProcessRow) {
        // WhoBrokeMyMac is a single process, so stopping it is quitting it.
        if let drill, drill.id == Guide.ownID { return askToQuit(drill) }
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
        let who = warning.map { ($0.id, $0.scene) }
        self.ask = nil
        // It became another program while the question was on show, so the answer was about something else.
        if case .stop(let r) = ask, case let new = upToDate(r), new.path != r.path { return askToStop(new) }
        if case .forceStop(let r) = ask, case let new = upToDate(r), new.path != r.path { self.ask = canStop(new) ? .forceStop(new) : nil; return }
        switch ask {
        case .quit(let a) where a.id == Guide.ownID: quitSelf()
        case .quit(let a): close(.app(a), force: false, as: who)
        case .stop(let r):
            // Stopping an app's main process is quitting the app, so do it the polite way.
            if let drill, r.intro.scene == .boss, canQuit(drill) { close(.app(drill), force: false, as: who) } else { close(.process(r), force: false, as: who) }
        case .forceStop(let r): close(.process(r), force: true, as: who)
        case .wait(let r): wait(for: r)
        case .forceQuit(let a): close(.app(a), force: true, as: who)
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

    func dismissClosing() {
        watching?.cancel()
        // It stayed, so it has nothing to come back from.
        if closing?.stage != .gone { departure = nil }
        closing = nil; arrange()
    }

    func close(_ target: Closing.Target, force: Bool, as who: (id: String, scene: Scene)?) {
        watching?.cancel()
        let own: (String, Scene) = switch target { case .app(let a): (a.id, .boss); case .process(let r): (r.id, r.intro.scene) }
        closing = Closing(target: target, actor: who?.id ?? own.0, scene: who?.scene ?? own.1)
        comeback = nil
        departure = depart(target)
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
            await self?.leave(target, since: start)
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
            if !ProcessControl.isRunning(key) { await leave(.app(app), since: start) } else { let ok = await accepted; if !Task.isCancelled { closing?.stage = ok == false ? .refused : .stuck } }
        }
    }

    /// It has really gone. The creature trembles for a moment if that was quick, bursts, and then the panel returns.
    private func leave(_ target: Closing.Target, since start: Date) async {
        let short = 0.6 - Date().timeIntervalSince(start)
        if state == .open, short > 0 { try? await Task.sleep(for: .seconds(short)) }
        guard !Task.isCancelled else { return }
        finished(target)
        guard closing != nil else { return }
        try? await Task.sleep(for: .seconds(1.2))
        if !Task.isCancelled, closing?.stage == .gone { closing = nil; arrange() }
    }

    private func finished(_ target: Closing.Target) {
        if state == .open { closing?.stage = .gone } else { closing = nil }
        departure?.at = now
        ask = nil; meeting = nil; chosen = nil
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

    // MARK: Coming back

    private func depart(_ target: Closing.Target) -> Departure {
        var d = Departure(target: target, home: drill, moment: mach_absolute_time(), at: now, program: nil)
        if case .process(let r) = target, let key = r.key, let p = Program.read(key, path: r.path) {
            // With a twin already running, another one is business as usual.
            let twins = snapshot?.apps.first { $0.app == drill }?.processes.filter { $0.path == r.path && $0.key != key && Program.read($0.key, path: $0.path) == p } ?? []
            if twins.isEmpty { d.program = p }
        }
        return d
    }

    /// Says so when something that was quit has started again, and why if that is certain.
    func lookForComeback(_ s: Snapshot) {
        if let c = comeback, now - c.at > 12 { comeback = nil }
        guard let d = departure, closing == nil else { return }
        guard now - d.at < 60 else { departure = nil; return }
        switch d.target {
        case .app(let a) where a.simulatedDevice != nil:
            guard let key = launcher(a), Program.isNew(key, since: d.moment) else { return }
            let test = tests(on: a)
            // With no test behind it, the person may have turned it on themselves.
            if test == nil, let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, ["com.apple.iphonesimulator", "com.apple.dt.Devices", "com.apple.dt.Xcode"].contains(front) { departure = nil; return }
            cameBack(a.name, a.id, test.map { Self.sentence($0, on: "it") } ?? "Something turned it on again.", home: nil)
        case .app(let a):
            let again = Self.running(a).filter { ProcessControl.key($0.processIdentifier).map { Program.isNew($0, since: d.moment) } == true }
            guard !again.isEmpty else { return }
            // In front, so the person opened it. That needs no telling.
            if again.contains(where: \.isActive) { departure = nil; return }
            cameBack(a.name, a.id, "Something opened it again.", home: nil)
        case .process(let r):
            guard let p = d.program else { departure = nil; return }
            guard let new = s.apps.first(where: { $0.app == d.home })?.processes.first(where: { $0.path == r.path && Program.isNew($0.key, since: d.moment) && Program.read($0.key, path: $0.path) == p }) else { return }
            cameBack(r.intro.title, "\(new.pid)-\(new.started)", "\(p.starter ?? "Something") started it again.", home: d.home)
        }
    }

    private func cameBack(_ name: String, _ actor: String, _ cause: String, home: AppIdentity?) {
        departure = nil; gain = nil
        comeback = Return(name: name, cause: cause, home: home, at: now)
        if state != .open { tell(Notice(title: "\(name) came back", detail: cause, actor: actor)) }
    }
}
