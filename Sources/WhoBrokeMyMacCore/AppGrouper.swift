import Darwin
import Foundation

/// Decides which app a process belongs to, so Chrome's helpers count as Chrome and `node` counts as Terminal.
final class AppGrouper {
    /// A process whose parent has closed gets a new parent, and may then belong elsewhere.
    private struct Key: Hashable { var pid: Int32, started: UInt64, parent: Int32 }
    private var cache: [Key: (app: AppIdentity, path: String, orphan: Int32?, family: [Int32])] = [:]
    /// The first name seen for each app, so two differently named copies don't take turns.
    private var names: [String: String] = [:]
    private var phones: [String: String] = [:]
    private var bundles: [String: AppIdentity] = [:]

    /// Private macOS function, so it is looked up at run time and may be missing.
    private let responsible: (@convention(c) (pid_t) -> pid_t)? = {
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(f, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    var asksMacOS: Bool { responsible != nil }

    func identify(_ p: ProcessCounters) -> (app: AppIdentity, path: String) {
        let r = look(p)
        return (r.app, r.path)
    }

    /// The parentless command-line process at the top of this one's family, if that is all there is to it.
    func orphan(_ p: ProcessCounters) -> Int32? { look(p).orphan }

    private func look(_ p: ProcessCounters) -> (app: AppIdentity, path: String, orphan: Int32?) {
        let key = Key(pid: p.pid, started: p.started, parent: p.parent)
        if let hit = cache[key] { return (hit.app, hit.path, hit.orphan) }
        // The process, then whatever launched it, and so on upwards.
        var chain = [Self.path(p.pid)], pids = [p.pid], pid = Self.parent(p.pid)
        while pid > 1, chain.count < 32 { chain.append(Self.path(pid)); pids.append(pid); pid = Self.parent(pid) }
        let owner = responsible.map { $0(p.pid) } ?? p.pid
        let path = chain[0]
        var app = Self.app(chain: chain, responsible: owner > 0 && owner != p.pid ? Self.path(owner) : "", bundle: identity)
        if app.id == "Simulator", let i = chain.firstIndex(where: { $0.hasSuffix("/launchd_sim") }), let phone = phone(pids[i]) { app = phone }
        let isOrphan = app == .macOS && pid == 1 && chain.allSatisfy { $0.hasPrefix("/bin/") || $0.hasPrefix("/usr/bin/") }
        app.name = names[app.id] ?? app.name
        names[app.id] = app.name
        let orphan = isOrphan ? pids.last : nil
        cache[key] = (app, path, orphan, pids)
        return (app, path, orphan)
    }

    private func phone(_ launcher: Int32) -> AppIdentity? {
        guard let id = Simulators.device(in: LaunchDetails.arguments(launcher)) else { return nil }
        let name = phones[id] ?? Simulators.name(of: id) ?? "Simulated device"
        phones[id] = name
        return AppIdentity(id: Simulators.prefix + id, name: name)
    }

    /// Forget processes that have exited, and any that turned into another program, as launcher scripts do. Their children go too.
    func keep(_ live: [Int32: ProcessCounters]) {
        cache = cache.filter { live[$0.key.pid]?.started == $0.key.started }
        let changed = Set(cache.filter { Self.hasChanged(from: $0.value.path, to: Self.path($0.key.pid)) }.map(\.key.pid))
        if !changed.isEmpty { cache = cache.filter { changed.isDisjoint(with: $0.value.family) } }
    }

    /// No path means the file was deleted or replaced by an update, while the same program runs on.
    static func hasChanged(from old: String, to new: String) -> Bool { !new.isEmpty && new != old }

    /// Picks the nearest real app that launched the process, then the one macOS holds responsible, then the tool at the top.
    static func app(chain: [String], responsible: String, bundle identity: (String) -> AppIdentity?) -> AppIdentity {
        if (chain + [responsible]).contains(where: { $0.contains("/CoreSimulator") }) {
            return AppIdentity(id: "Simulator", name: "Simulator helpers")
        }
        if let bundle = (chain + [responsible]).lazy.compactMap(appBundle).first {
            // Dock, Spotlight and similar live in /System/Library. Finder does too, but people know it as an app.
            if bundle.hasPrefix("/System/Library/"), !bundle.hasSuffix("/Finder.app") { return .macOS }
            return identity(bundle) ?? AppIdentity(id: bundle, name: String(bundle.split(separator: "/").last!.dropLast(4)))
        }
        let system = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/bin/", "/sbin/", "/Library/Apple/"]
        guard let path = chain.last(where: { p in !p.isEmpty && !system.contains(where: p.hasPrefix) }) else { return .macOS }
        let name = Guide.toolName(path)
        return AppIdentity(id: path.hasSuffix("/" + name) ? path : name, name: name)
    }

    /// The outermost app holding this file. Developer tools and Python are packaged inside apps but are not apps to people.
    private static func appBundle(_ path: String) -> String? {
        let tools = ["/Contents/Developer/", "/Library/Developer/", "/Python.framework/", "/Python3.framework/"]
        guard !tools.contains(where: path.contains), let r = path.range(of: ".app/") else { return nil }
        return path[..<r.lowerBound] + ".app"
    }

    /// Copies of one app in different folders share a bundle identifier, so they count as one app.
    private func identity(_ path: String) -> AppIdentity? {
        if let hit = bundles[path] { return hit }
        guard let bundle = Bundle(path: path), let id = bundle.bundleIdentifier else { return nil }
        // Finder's name for installed apps. Elsewhere the folder name can be technical, so prefer the app's own.
        let finder = FileManager.default.displayName(atPath: path)
        let shown = finder.hasSuffix(".app") ? String(finder.dropLast(4)) : finder
        let own = bundle.infoDictionary?["CFBundleDisplayName"] as? String ?? bundle.infoDictionary?["CFBundleName"] as? String
        let app = AppIdentity(id: id, name: path.contains("/Applications/") ? shown : own ?? shown)
        bundles[path] = app
        return app
    }

    static func path(_ pid: Int32) -> String {
        var b = [UInt8](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &b, UInt32(b.count))
        return n > 0 ? String(decoding: b.prefix(Int(n)), as: UTF8.self) : ""
    }

    static func parent(_ pid: Int32) -> Int32 {
        var b = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &b, size) == size ? Int32(bitPattern: b.pbsi_ppid) : 0
    }
}
