import Darwin
import Foundation
import Security

/// How a process was started. Arguments can hold passwords, so only the parts `Guide` recognises are ever shown.
public struct LaunchDetails: Sendable {
    public var path: String
    public var arguments: [String]
    public var folder: String
    public var parentPath: String
    public var key: ProcessKey

    public init(path: String, arguments: [String] = [], folder: String = "", parentPath: String = "", key: ProcessKey = ProcessKey(pid: 0, started: 0)) {
        self.path = path; self.arguments = arguments; self.folder = folder; self.parentPath = parentPath; self.key = key
    }

    public static func read(_ key: ProcessKey, path: String) -> LaunchDetails {
        LaunchDetails(path: path, arguments: arguments(key.pid), folder: folder(key.pid), parentPath: AppGrouper.path(AppGrouper.parent(key.pid)), key: key)
    }

    static func arguments(_ pid: Int32) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        return parse(Array(buf.prefix(size)))
    }

    /// A count, the program's path, padding, the arguments, and then the environment, which is left out.
    /// A program that renames itself writes over its own arguments, and then the count reaches into the environment. `Guide.fileName` turns those entries away.
    static func parse(_ b: [UInt8]) -> [String] {
        guard b.count > 4 else { return [] }
        let count = b.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var i = 4, out: [String] = []
        while i < b.count, b[i] != 0 { i += 1 }
        // The path is padded to a multiple of 8. Skipping every zero instead would skip an empty first argument, and then read one line of the environment.
        i = 4 + (i - 4 + 8) / 8 * 8
        while out.count < count, i < b.count {
            let start = i
            while i < b.count, b[i] != 0 { i += 1 }
            out.append(String(decoding: b[start..<i], as: UTF8.self))
            i += 1
        }
        return out
    }

    private static func folder(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Who signed this file, if the signature holds up. Reads the file, so call it away from the main thread.
    public static func developer(of path: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var rule: SecRequirement?
        SecRequirementCreateWithString("anchor apple generic" as CFString, [], &rule)
        guard SecStaticCodeCheckValidity(code, [SecCSFlags(rawValue: kSecCSDoNotValidateResources), .noNetworkAccess], rule) == errSecSuccess else { return nil }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard let leaf = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
              let name = SecCertificateCopySubjectSummary(leaf) as String? else { return nil }
        return developerName(name)
    }

    /// "Developer ID Application: Figma, Inc. (T8RA8NE3B7)" becomes "Figma, Inc."
    static func developerName(_ certificate: String) -> String {
        // Apple signs every App Store app with this one, whoever made it.
        if certificate == "Apple Mac OS Application Signing" { return "the Mac App Store" }
        if certificate == "Software Signing" || certificate.hasPrefix("Apple Mac OS") || certificate.hasPrefix("macOS") { return "Apple" }
        var s = certificate.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? certificate
        if s.hasSuffix(")"), let r = s.range(of: " (", options: .backwards) { s = String(s[..<r.lowerBound]) }
        return s
    }
}

/// Stops one process, after checking it is still the same one.
public enum ProcessControl {
    public static func isRunning(_ k: ProcessKey) -> Bool {
        var u = rusage_info_v0()
        let ok = withUnsafeMutablePointer(to: &u) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(k.pid, RUSAGE_INFO_V0, $0) }
        }
        guard ok == 0, u.ri_proc_start_abstime == k.started else { return false }
        // A finished process waits as a zombie until its parent notices. macOS only describes one when the third value is 1.
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        if proc_pidinfo(k.pid, PROC_PIDTBSDINFO, 1, &b, size) == size { return b.pbi_status != UInt32(SZOMB) }
        // Being refused an answer isn't a sign that it has finished.
        return errno != ESRCH
    }

    /// The program it is running now. A process can turn into another program without changing its number.
    public static func path(_ k: ProcessKey) -> String? {
        let path = AppGrouper.path(k.pid)
        return isRunning(k) && !path.isEmpty ? path : nil
    }

    /// The full identity of a running process, so that a reused number can't be mistaken for it.
    public static func key(_ pid: Int32) -> ProcessKey? {
        var u = rusage_info_v0()
        let ok = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) } }
        return ok == 0 ? ProcessKey(pid: pid, started: u.ri_proc_start_abstime) : nil
    }

    /// A waiting shell ignores the usual request to stop. It does end when hung up on, which is what closing its terminal tab does.
    private static func isShell(_ pid: pid_t) -> Bool {
        var b = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &b, UInt32(b.count)) > 0 else { return false }
        return ["zsh", "bash", "fish", "sh", "dash"].contains(String(cString: b).split(separator: "/").last.map(String.init) ?? "")
    }

    /// Asks it to stop, or with `force` ends it at once. False if macOS refused.
    public static func stop(_ k: ProcessKey, force: Bool) -> Bool {
        guard k.pid > 1, k.pid != getpid(), isRunning(k) else { return false }
        return kill(k.pid, force ? SIGKILL : isShell(k.pid) ? SIGHUP : SIGTERM) == 0
    }
}
