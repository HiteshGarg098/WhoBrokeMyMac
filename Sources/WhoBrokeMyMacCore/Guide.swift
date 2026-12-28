import Foundation

/// The small dot animation of a process's job.
public enum Scene: String, CaseIterable, Sendable {
    case page, wave, boss, net, build, type, chat, draw, plot, music, what, beat, store
    /// A cup of coffee, cold and then steaming.
    case cup, brew
}

/// What a process says about itself.
public struct Introduction: Sendable, Equatable {
    public var title: String
    public var scene: Scene
    /// First person, a full sentence.
    public var says: String
    public var busyWhen: String?
    /// Completes "If you stop me, …". Nil means it must not be stopped from here.
    public var ifStopped: String?
    public var isRecognised = true
    /// It does one job and then closes, so waiting for it to finish makes sense.
    public var isJob = false

    public init(title: String, scene: Scene, says: String, busyWhen: String? = nil, ifStopped: String? = nil, isRecognised: Bool = true) {
        self.title = title; self.scene = scene; self.says = says; self.busyWhen = busyWhen; self.ifStopped = ifStopped; self.isRecognised = isRecognised
    }
}

/// Explains processes in plain words, offline. It says so when it doesn't know, and never guesses.
///
/// To add a common tool, add a line to `tools`. Test the "if stopped" text by really stopping the process.
public enum Guide {
    public static let ownID = "app.whobrokemymac.notch"

    public static func introduce(_ d: LaunchDetails, app: AppIdentity, isMain: Bool) -> Introduction {
        let name = commonName(d)
        if app.id == ownID {
            return Introduction(title: app.name, scene: .beat, says: "I'm WhoBrokeMyMac. I read usage and draw this panel.", busyWhen: "This panel is open")
        }
        var i = isMain ? Introduction(title: app.name, scene: .boss, says: "I run \(app.name) and its windows.",
                                      busyWhen: "\(app.name) is starting up or doing a lot at once", ifStopped: "all of \(app.name) closes.")
            : helper(d, name, app) ?? webKit(name, app) ?? runtime(d, name) ?? shell(d, name) ?? tool(name) ?? system(d, name) ?? simulated(d, name, app) ?? Introduction(
                title: name, scene: .what, says: "WhoBrokeMyMac doesn't recognise me.", ifStopped: "WhoBrokeMyMac can't tell what will happen.", isRecognised: false)
        if ["node", "bun", "deno"].contains(name), runsOneJob(d.arguments) { i.isJob = true }
        if i.isJob, tools[name]?.1 == .build, !buildEnds(name, d.arguments) { i.isJob = false }
        // Editors keep some git helpers running all day.
        if name == "git" { i.isJob = d.arguments.dropFirst().contains { ["clone", "fetch", "pull", "push", "gc", "lfs", "checkout", "repack"].contains($0) } }
        if app.isLeftover, app == LeftoverWatch.identity(d.key, path: d.path) {
            i.scene = .what; i.isRecognised = true
            i.says = "I'm still busy, but whatever started me has closed. I may be a leftover."
            i.busyWhen = "I'm caught in a loop, or doing a job someone left running"
            i.ifStopped = "my job ends. That's fine, unless you left me running on purpose."
        }
        // Only the apps on a simulated phone are safe to stop one by one. The phone's own parts are not.
        if app.id == "Simulator" || (app.simulatedDevice != nil && !d.path.contains("/Containers/Bundle/Application/")) { i.ifStopped = nil }
        if app == .macOS || app.id == "com.apple.finder" { i.ifStopped = nil }
        return i
    }

    static let jobs: Set<String> = ["rsync", "tar", "zip", "unzip", "ditto", "curl", "scp", "cp", "sleep", "hdiutil"]

    /// A quick look at the name, before reading how it was launched.
    static func mayBeJob(_ path: String) -> Bool {
        let name = toolName(path)
        if ["gnumake", "swift-package"].contains(name) { return true }
        return jobs.contains(name) || ["node", "bun", "deno"].contains(name) || tool(name)?.isJob == true
    }

    /// Words that keep a tool running until someone stops it.
    static func isEndless(_ words: [String]) -> Bool {
        words.contains { ["--watch", "--watchAll", "-watch", "watch", "dev", "serve", "start", "server"].contains($0) || $0.hasPrefix("--watch=") && $0 != "--watch=false" }
    }

    /// Build tools end by themselves, unless asked to watch or to run what they built.
    static func buildEnds(_ name: String, _ arguments: [String]) -> Bool {
        let words = Array(arguments.dropFirst())
        // For Xcode these are only ever names of schemes and folders.
        if name == "xcodebuild" { return true }
        if name == "tsc", words.contains("-w") { return false }
        if ["cargo", "go"].contains(name), words.first == "run" { return false }
        return !isEndless(words)
    }

    /// `npm run build` ends by itself. `npm run dev` doesn't.
    static func runsOneJob(_ arguments: [String]) -> Bool {
        let words = arguments.dropFirst().prefix(4).flatMap { $0.split(separator: " ") } + (arguments.first?.split(separator: " ").dropFirst() ?? [])
        return !isEndless(words.map(String.init)) && words.contains { ["build", "install", "ci", "test", "export"].contains($0) }
    }

    /// Some tools install as ".../claude/versions/2.1.348". Name those after the tool, not the version.
    static func toolName(_ path: String) -> String {
        path.split(separator: "/").last { $0 != "versions" && !$0.allSatisfy { $0.isNumber || $0 == "." } }.map(String.init) ?? "Unknown"
    }

    /// Apple's `make` is really a file called gnumake, and `swift build` is one called swift-package. Use the name people type.
    static func commonName(_ d: LaunchDetails) -> String {
        let name = toolName(d.path)
        if name == "gnumake" { return "make" }
        if name == "swift-package", let typed = d.arguments.first.map(toolName), typed.hasPrefix("swift-") { return typed }
        return name
    }

    // MARK: Helpers inside apps

    private static let browsers = ["com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac", "com.brave.Browser",
                                   "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"]

    /// Chrome, Edge and every app built on Electron say what each helper is for when they launch it.
    private static func helper(_ d: LaunchDetails, _ name: String, _ app: AppIdentity) -> Introduction? {
        func value(_ flag: String) -> String? { d.arguments.first { $0.hasPrefix(flag + "=") }.map { String($0.dropFirst(flag.count + 1)) } }
        let a = app.name
        if name.contains("crashpad_handler") {
            return Introduction(title: "Crash reporter", scene: .beat, says: "I wait in case \(a) crashes, then write a report.", busyWhen: "\(a) has just crashed",
                                ifStopped: "\(a) keeps running, but its next crash may not be reported.")
        }
        guard d.path.contains(".app/"), let kind = value("--type") else { return nil }
        switch kind {
        case "renderer" where d.arguments.contains("--extension-process"):
            return Introduction(title: "Extension helper", scene: .build, says: "I run one or more of your \(a) extensions.",
                                busyWhen: "An extension is working in the background", ifStopped: "those extensions stop until they are reloaded.")
        case "renderer" where browsers.contains(app.id):
            return Introduction(title: "Tab helper", scene: .page, says: "I run what's inside one or more of your open tabs.",
                                busyWhen: "A page has video, ads or a stuck script", ifStopped: "those tabs show an error until you reload them. Anything typed there may be lost.")
        case "renderer":
            return Introduction(title: "Window helper", scene: .page, says: "I draw what you see in a \(a) window.",
                                busyWhen: "The window is showing a lot, or something in it is stuck", ifStopped: "that window may go blank or close, and recent changes may be lost.")
        case "gpu-process":
            return Introduction(title: "GPU helper", scene: .wave, says: "I put \(a)'s graphics on your screen.",
                                busyWhen: "Video is playing or a lot is moving", ifStopped: "\(a) usually starts a new one. Its windows may flicker.")
        case "utility":
            let job = value("--utility-sub-type") ?? ""
            if job.hasPrefix("network.") {
                return Introduction(title: "Network helper", scene: .net, says: "I send and fetch everything \(a) needs from the internet.",
                                    busyWhen: "Something large is downloading or uploading", ifStopped: "\(a) usually starts a new one. Downloads may fail.")
            }
            if job.hasPrefix("audio.") {
                return Introduction(title: "Audio helper", scene: .music, says: "I play the sound in \(a).",
                                    busyWhen: "Something is playing", ifStopped: "sound in \(a) cuts out, usually for a moment.")
            }
            if job.hasPrefix("storage.") {
                return Introduction(title: "Storage helper", scene: .store, says: "I save and load data for \(a).",
                                    busyWhen: "Sites or files are saving a lot", ifStopped: "\(a) usually starts a new one. Very recent changes may be lost.")
            }
            if job.hasPrefix("video_capture.") {
                return Introduction(title: "Camera helper", scene: .wave, says: "I bring your camera's picture into \(a).",
                                    busyWhen: "You're on a video call", ifStopped: "your camera picture stops in \(a).")
            }
            return Introduction(title: "Background helper", scene: .build, says: "I do background work for \(a).",
                                busyWhen: "\(a) or one of its add-ons is working behind the scenes", ifStopped: "part of \(a) may stop working until you reopen it.")
        default: return nil
        }
    }

    /// Safari, Mail and other apps that show web pages through macOS.
    private static func webKit(_ name: String, _ app: AppIdentity) -> Introduction? {
        let a = app == .macOS ? "an app" : app.name
        switch name {
        case "com.apple.WebKit.WebContent":
            return Introduction(title: "Page helper", scene: .page, says: "I run a web page shown by \(a).", busyWhen: "The page has video, ads or a stuck script",
                                ifStopped: "that page reloads or goes blank. Anything typed there may be lost.")
        case "com.apple.WebKit.Networking":
            return Introduction(title: "Network helper", scene: .net, says: "I fetch web pages and downloads for \(a).", busyWhen: "Large downloads are running",
                                ifStopped: "a new one usually starts. Downloads may fail.")
        case "com.apple.WebKit.GPU":
            return Introduction(title: "GPU helper", scene: .wave, says: "I draw web pages and video for \(a).", busyWhen: "Video is playing",
                                ifStopped: "a new one usually starts. Pages may flicker.")
        default: return nil
        }
    }

    // MARK: Developer tools

    /// Programs that run someone else's script. The script and its folder say far more than "node" does.
    private static func runtime(_ d: LaunchDetails, _ name: String) -> Introduction? {
        guard let kind = runtimeKind(name) else { return nil }
        let place = folderName(d.folder).map { " in \($0)" } ?? ""
        let what = script(d.arguments, kind: kind).map { "I'm running \($0)\(place)." } ?? "I'm running a \(kind.capitalized) program\(place)."
        return Introduction(title: kind, scene: ["python", "ruby", "perl"].contains(kind) ? .plot : .type, says: what,
                            busyWhen: "The program is working, or caught in a loop", ifStopped: "that program ends, and anything it hasn't saved is lost.")
    }

    /// "python" for "python3.12".
    private static func runtimeKind(_ name: String) -> String? {
        let lower = name.lowercased()
        return ["node", "bun", "deno", "python", "ruby", "java", "php", "perl"].first { lower == $0 || (lower.hasPrefix($0) && lower.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." }) }
    }

    /// Options followed by a separate value, which isn't the script.
    private static let valueOptions: [String: Set<String>] = ["node": ["-r", "--require", "--import", "--loader"], "bun": ["-r", "--require", "--import", "--loader"],
                                                              "python": ["-W", "-X"], "ruby": ["-I", "-r"], "perl": ["-I"]]

    /// Only ever a file or module name, never the rest of the command line.
    static func script(_ arguments: [String], kind known: String? = nil) -> String? {
        // A program that has renamed itself has written over its arguments, so nothing after its name can be trusted.
        guard let typed = arguments.first.map(toolName), let kind = known ?? runtimeKind(typed), typed.lowercased().hasPrefix(kind) else { return nil }
        var rest = arguments.dropFirst()
        while let a = rest.popFirst() {
            if a == "-m" { return rest.first.flatMap(clean) }
            if a == "-jar" { continue }
            if hasCode(a, kind: kind) { return nil }
            if ["-c", "-e", "-p", "--eval", "--print", "-cp", "-classpath", "-"].contains(a) { return nil }
            if valueOptions[kind]?.contains(a) == true { _ = rest.popFirst(); continue }
            if a.hasPrefix("-") { continue }
            guard let parts = fileName(a) else { return nil }
            // ".../node_modules/vite/bin/vite.js" is "vite" to a person.
            if let i = parts.lastIndex(of: "node_modules"), i + 1 < parts.count {
                let p = parts[i + 1]
                if p == ".bin" || p.hasPrefix("@") { return i + 2 < parts.count ? clean(parts[i + 2]) : nil }
                return clean(p)
            }
            return parts.last.flatMap(clean)
        }
        return nil
    }

    /// Whether an option carries a program typed straight into the command, such as `-e`, or `-pe` and `-uc` where several are run together.
    static func hasCode(_ option: String, kind: String) -> Bool {
        if option.hasPrefix("--") { return ["--eval", "--print"].contains { option == $0 || option.hasPrefix($0 + "=") } }
        // The letters that take code, and those that take the rest of the option as their value.
        let letters: [String: (code: String, value: String)] = ["node": ("ep", "rC"), "bun": ("ep", "rc"), "python": ("c", "mWXQ"), "ruby": ("e", "CEFIirx"),
                                                                "perl": ("eE", "DFIMVimx"), "php": ("rBRE", "cdfFzSt")]
        guard option.hasPrefix("-"), let l = letters[kind] else { return false }
        for c in option.dropFirst() {
            if l.code.contains(c) { return true }
            if c == ":" || l.value.contains(c) { return false }
        }
        return false
    }

    /// The parts of a path. Nil for a setting such as `NAME=value` and for a web address, because either can hold a password.
    private static func fileName(_ a: String) -> [String]? {
        a.contains("=") || a.contains("://") ? nil : a.split(separator: "/").map(String.init)
    }

    private static func clean(_ s: String) -> String? {
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._- "))
        return !s.isEmpty && s.count <= 40 && s.unicodeScalars.allSatisfy(ok.contains) ? s : nil
    }

    static func folderName(_ path: String, home: String = NSHomeDirectory()) -> String? {
        if path.isEmpty || path == "/" { return nil }
        if path == home { return "your home folder" }
        return path.split(separator: "/").last.map { "the \($0) folder" }
    }

    /// A shell is either waiting for someone to type or working through a script. Its launch arguments say which.
    private static func shell(_ d: LaunchDetails, _ name: String) -> Introduction? {
        guard ["zsh", "bash", "fish", "sh", "dash"].contains(name) else { return nil }
        if d.arguments.isEmpty {
            return Introduction(title: name, scene: .type, says: "I run commands.", busyWhen: "A command is working", ifStopped: "whatever I'm running may end too.")
        }
        if let script = d.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            let isCommand = d.arguments.contains { $0.hasPrefix("--") ? $0.hasPrefix("--command") || $0.hasPrefix("--init-command") : $0.hasPrefix("-") && $0.lowercased().contains("c") }
            let what = isCommand ? nil : fileName(script)?.last.flatMap(clean), place = folderName(d.folder).map { " in \($0)" } ?? ""
            return Introduction(title: name, scene: .type, says: "I'm running \(what ?? "a set of commands")\(place).", busyWhen: "The commands are working, or caught in a loop",
                                ifStopped: "those commands end partway through.")
        }
        return Introduction(title: name, scene: .type, says: "I read the commands typed in one terminal session.", busyWhen: "A command prints a lot of text",
                            ifStopped: "that terminal session ends, and so may anything running in it.")
    }

    private static let compiler = ("I turn source code into a program.", Scene.build, "A build is running", "the current build fails.")

    private static let tools: [String: (String, Scene, String, String)] = [
        "swift-frontend": compiler, "clang": compiler, "rustc": compiler, "ld": compiler, "swiftc": compiler, "tsc": compiler,
        "swift-build": compiler, "swift-test": compiler, "xcodebuild": compiler, "cargo": compiler, "make": compiler, "ninja": compiler, "go": compiler,
        "SourceKitService": ("I check and complete your Swift code as you type.", .type, "Xcode is indexing a project", "code completion pauses until a new one starts."),
        "sourcekit-lsp": ("I check and complete your Swift code as you type.", .type, "A project is being indexed", "code completion stops until your editor restarts it."),
        "git": ("I keep track of versions of your files.", .store, "A large project is being checked, fetched or cloned", "that Git command ends early."),
        "ssh": ("I hold a secure connection to another computer.", .net, "Files or lots of text are moving across", "that connection closes."),
        "ssh-agent": ("I remember your unlocked SSH keys.", .store, "Connections are opening", "you may be asked for your key's passphrase again."),
        "postgres": ("I'm a PostgreSQL database, or one of its workers.", .store, "Queries are running", "apps using this database lose their connection."),
        "mysqld": ("I'm a MySQL database.", .store, "Queries are running", "apps using this database lose their connection."),
        "redis-server": ("I'm a Redis data store.", .store, "Apps are reading and writing a lot", "apps using it lose their connection, and very recent data may be lost."),
        "ffmpeg": ("I convert video and sound.", .wave, "A conversion is running", "the file I'm making is left unfinished."),
        "caffeinate": ("I keep your Mac awake.", .beat, "Almost never", "your Mac can go to sleep again."),
        "claude": ("I'm Claude Code, working in a terminal or editor.", .type, "A task is running", "that session ends in the middle of its work."),
    ]

    private static func tool(_ name: String) -> Introduction? {
        guard let t = tools[name] else { return nil }
        var i = Introduction(title: name, scene: t.1, says: t.0, busyWhen: t.2, ifStopped: t.3)
        i.isJob = t.1 == .build || name == "git" || name == "ffmpeg"
        return i
    }

    // MARK: macOS

    private static let services: [String: (String, Scene, String)] = [
        "mds": ("I keep Spotlight's search index.", .store, "Many files have changed"),
        "mds_stores": ("I keep Spotlight's search index.", .store, "Many files have changed"),
        "mdworker_shared": ("I read files so Spotlight can find them.", .store, "Many files have changed"),
        "WindowServer": ("I draw every window on your screen.", .wave, "Many windows are open or moving"),
        "Dock": ("I run the Dock, Mission Control and your desktops.", .boss, "Windows are being rearranged"),
        "Finder": ("I show your files and desktop.", .boss, "Files are being copied"),
        "photoanalysisd": ("I recognise people and things in your photos.", .draw, "New photos have arrived"),
        "cloudd": ("I keep iCloud data in step.", .net, "A lot is syncing"),
        "bird": ("I keep iCloud Drive in step.", .net, "Files are syncing"),
        "cfprefsd": ("I read and save app settings.", .store, "Apps are changing many settings"),
        "distnoted": ("I pass messages between apps.", .chat, "Apps are sending each other a lot"),
        "coreaudiod": ("I play all your Mac's sound.", .music, "Sound is playing"),
        "ControlCenter": ("I run Control Center and menu bar items.", .boss, "Menu bar items are updating"),
        "NotificationCenter": ("I show notifications and widgets.", .chat, "Widgets are updating"),
    ]

    private static func system(_ d: LaunchDetails, _ name: String) -> Introduction? {
        let places = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/bin/", "/sbin/", "/Library/Apple/"]
        guard places.contains(where: d.path.hasPrefix) else { return nil }
        if ["/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/"].contains(where: d.path.hasPrefix) {
            var i = Introduction(title: name, scene: .type, says: "I'm a command-line tool that comes with macOS.", ifStopped: "whatever is using me may fail.")
            i.isJob = jobs.contains(name)
            return i
        }
        let s = services[name]
        return Introduction(title: name, scene: s?.1 ?? .beat, says: s?.0 ?? "I'm a part of macOS.", busyWhen: s?.2,
                            ifStopped: "macOS may start it again. The app using it could misbehave.")
    }

    private static func simulated(_ d: LaunchDetails, _ name: String, _ app: AppIdentity) -> Introduction? {
        guard app.id == "Simulator" || app.simulatedDevice != nil else { return nil }
        if d.path.contains("/Containers/Bundle/Application/") {
            return Introduction(title: name, scene: .page, says: "I'm an app running on a simulated device.", busyWhen: "The app is working, or caught in a loop", ifStopped: "that app closes on the simulated device.")
        }
        return Introduction(title: name, scene: .beat, says: app.simulatedDevice == nil ? "I help run every simulated device." : "I'm a part of this simulated device.", busyWhen: "A simulated device is starting up or working hard",
                            ifStopped: "the simulated device may misbehave until you restart it.")
    }

    // MARK: Claude Code

    /// What a session says, from its own status.
    public static func introduce(_ s: ClaudeSession) -> Introduction {
        let title = "Claude in \(s.folder)"
        return switch s.status {
        case .working: Introduction(title: title, scene: .type, says: "I'm working in the \(s.folder) folder.", busyWhen: "I'm using tools or running builds", ifStopped: "this session ends in the middle of its work.")
        case .idle: Introduction(title: title, scene: .beat, says: "I'm waiting for your next message.", busyWhen: "You give me something to do", ifStopped: "this session closes.")
        case .waiting: Introduction(title: title, scene: .chat, says: "I've stopped, because I need an answer from you.", busyWhen: "You answer me", ifStopped: "this session closes before its work is done.")
        }
    }

    // MARK: Unknown

    /// The facts that can be checked about a process nobody recognises.
    public static func facts(_ d: LaunchDetails, developer: String?, home: String = NSHomeDirectory()) -> String {
        let parent = d.parentPath.split(separator: "/").last.map(String.init)
        let folder = d.path.split(separator: "/").dropLast()
        // "Inside Raycast.app" means more to people than "the MacOS folder" within it.
        let bundle = folder.last { p in [".app", ".xpc", ".framework", ".appex"].contains(where: p.hasSuffix) }
        let place = bundle.map { "inside " + $0 } ?? folderName("/" + folder.joined(separator: "/"), home: home)
        var out = ""
        if let parent, parent != "launchd" { out = "Started by \(parent)" }
        if let place { out += (out.isEmpty ? "Runs " : ", ") + (bundle == nil ? "from " : "") + place }
        if !out.isEmpty { out += ". " }
        return out + (developer.map { "Signed by " + ($0.hasSuffix(".") ? $0 : $0 + ".") } ?? "No verified developer.")
    }
}
