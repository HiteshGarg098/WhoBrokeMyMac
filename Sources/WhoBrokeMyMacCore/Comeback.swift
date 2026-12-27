import Darwin
import Foundation

/// How a process was started, noted before it is stopped, so that a new one can be recognised as the same thing coming back.
public struct Program: Sendable, Equatable {
    var path: String, arguments: [String]
    public var parent: Int32

    init(path: String, arguments: [String], parent: Int32) { self.path = path; self.arguments = arguments; self.parent = parent }

    /// Nil for shells, because opening another terminal tab isn't the old one coming back.
    public static func read(_ key: ProcessKey, path: String) -> Program? {
        let name = Guide.toolName(path)
        guard !path.isEmpty, !["zsh", "bash", "fish", "sh", "dash", "login"].contains(name) else { return nil }
        let a = LaunchDetails.arguments(key.pid)
        return a.isEmpty ? nil : Program(path: path, arguments: a, parent: AppGrouper.parent(key.pid))
    }

    /// Started since `moment`, and still there after two seconds, so that something brief isn't mistaken for a return.
    public static func isNew(_ key: ProcessKey, since moment: UInt64) -> Bool {
        key.started > moment && RunningJob.age(key.started) >= 2
    }

    /// The name of whatever starts it, when that is certain. A process under launchd may have been started by anything.
    public var starter: String? {
        guard parent > 1 else { return nil }
        let name = Guide.toolName(AppGrouper.path(parent))
        return name.isEmpty ? nil : name
    }
}

/// Xcode running tests on a simulated phone. It turns the phone back on whenever it is shut down.
public struct PhoneTest: Sendable, Equatable {
    /// The project's name, if the command gave one.
    public var project: String?

    /// `phones` are the names of the phones that are on, because a command may give a name in place of an identifier.
    public static func find(on device: String, named name: String, phones: [String], in s: Snapshot) -> PhoneTest? {
        for a in s.apps { for p in a.processes where p.path.hasSuffix("/xcodebuild") {
            if let t = match(LaunchDetails.arguments(p.pid), device: device, name: name, phones: phones) { return t }
        } }
        return nil
    }

    static func match(_ arguments: [String], device: String, name: String, phones: [String]) -> PhoneTest? {
        // These stand alone. After any other option, "test" would be its value, such as a scheme's name.
        let alone: Set<String> = ["-quiet", "-verbose", "-json", "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration", "-hideShellScriptEnvironment", "-skipMacroValidation", "-skipPackagePluginValidation"]
        var tests = false, here = false, names: [String: String] = [:]
        for (i, a) in arguments.enumerated().dropFirst() {
            let before = arguments[i - 1]
            if i > 1, before.hasPrefix("-"), !alone.contains(before) {
                if before == "-destination" {
                    for part in a.split(separator: ",") {
                        let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                        guard pair.count == 2 else { continue }
                        if pair[0] == "id", pair[1].caseInsensitiveCompare(device) == .orderedSame { here = true }
                        // Two phones can share a name, and then it could be either.
                        if pair[0] == "name", pair[1] == name, phones.filter({ $0 == name }).count <= 1 { here = true }
                    }
                } else { names[before] = a }
            } else if a == "test" || a == "test-without-building" { tests = true }
        }
        guard tests, here else { return nil }
        let file = (names["-workspace"] ?? names["-project"]).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
        return PhoneTest(project: file ?? names["-scheme"])
    }
}
