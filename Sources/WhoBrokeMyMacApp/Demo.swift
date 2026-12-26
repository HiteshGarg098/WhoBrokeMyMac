#if TESTING
import AppKit
import WhoBrokeMyMacCore

/// Draws the README's pictures: the real app with made-up readings, so nobody's own apps are in them.
@MainActor
enum Demo {
    private static let mb = 1_048_576.0
    private struct Part { var name: String, arguments: [String] = [], cpu: Double, memory: Double }
    private struct App { var id: String, name: String, cpu: Double, memory: Double, gpu = 0.0, energy = 0.0, network = 0.0, disk = 0.0, parts: [Part] = [] }

    private static let apps = [
        App(id: "com.google.Chrome", name: "Google Chrome", cpu: 0.31, memory: 3900, gpu: 0.12, energy: 5.2, network: 900_000, disk: 400_000, parts: [
            Part(name: "Google Chrome Helper (Renderer)", arguments: ["--type=renderer"], cpu: 0.262, memory: 1700),
            Part(name: "Google Chrome Helper (GPU)", arguments: ["--type=gpu-process"], cpu: 0.021, memory: 610),
            Part(name: "Google Chrome Helper", arguments: ["--type=utility", "--utility-sub-type=network.mojom.NetworkService"], cpu: 0.012, memory: 190),
            Part(name: "Google Chrome Helper (Renderer)", arguments: ["--type=renderer", "--extension-process"], cpu: 0.009, memory: 420),
            Part(name: "Google Chrome Helper", arguments: ["--type=utility", "--utility-sub-type=storage.mojom.StorageService"], cpu: 0.006, memory: 980)]),
        App(id: "com.apple.dt.Xcode", name: "Xcode", cpu: 0.072, memory: 2100, energy: 1.1, disk: 3_000_000),
        App(id: "macOS", name: "macOS", cpu: 0.05, memory: 2600, gpu: 0.05, energy: 0.6, network: 12_000, disk: 900_000),
        App(id: "com.figma.Desktop", name: "Figma", cpu: 0.031, memory: 1200, gpu: 0.09, energy: 0.5, network: 40_000),
        App(id: "com.tinyspeck.slackmacgap", name: "Slack", cpu: 0.018, memory: 760, energy: 0.2, network: 9_000),
        App(id: "com.spotify.client", name: "Spotify", cpu: 0.012, memory: 410, energy: 0.2, network: 42_000),
        App(id: "com.apple.Terminal", name: "Terminal", cpu: 0.008, memory: 220, energy: 0.1),
        App(id: "com.apple.mail", name: "Mail", cpu: 0.005, memory: 340, energy: 0.1, network: 2_000),
        App(id: "com.apple.Notes", name: "Notes", cpu: 0.002, memory: 180),
        App(id: "com.apple.iCal", name: "Calendar", cpu: 0.001, memory: 150),
    ]

    /// Numbers no real process has, so nothing here can touch one.
    private static func pid(_ app: Int, _ part: Int) -> Int { 900_000 + app * 100 + part }

    private static func reading(calm: Bool = false, seconds: Double = 1) -> Snapshot {
        func usage(_ v: [String: Double]) -> [String: Double] {
            ["cpu": 0, "memory": 0, "gpu": 0, "energy": 0, "network": 0, "disk": 0].merging(v) { $1 }
        }
        var sum = usage([:]), list: [[String: Any]] = []
        for (n, a) in apps.enumerated() {
            let ease = calm && n == 0 ? 0.12 : 1
            let u = usage(["cpu": a.cpu * ease, "memory": a.memory * mb, "gpu": a.gpu, "energy": a.energy * ease, "network": a.network, "disk": a.disk])
            for (k, v) in u { sum[k]! += v }
            let parts = a.parts.isEmpty ? [Part(name: a.name, cpu: a.cpu, memory: a.memory)] : a.parts
            list.append(["app": ["id": a.id, "name": a.name], "usage": u, "processes": parts.enumerated().map { i, p in
                ["pid": pid(n, i), "started": 1, "name": p.name, "path": "/Applications/\(a.name).app/Contents/\(p.name)",
                 "usage": usage(["cpu": p.cpu * ease, "memory": p.memory * mb])] as [String: Any]
            }])
        }
        let all: [String: Any] = ["seconds": seconds, "total": sum, "memoryCapacity": 16_384 * mb, "pressure": 1, "swapUsed": 0, "apps": list,
                                  "hiddenProcessCount": 0, "unavailable": [String](), "onBattery": false, "awake": [Any](), "claude": [Any]()]
        return try! JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: all))
    }

    /// Hangs the window from the top of a plain dark desktop, the way it hangs from the edge of the screen.
    private static func save(_ c: NotchController, _ name: String, _ dir: URL, height: CGFloat? = nil) {
        guard let shot = SelfTest.picture(of: c.panel) else { return print("FAIL no picture of \(name)") }
        let scale = CGFloat(shot.width) / c.panel.frame.width, size = CGSize(width: c.model.layout.size(.open).width + 80, height: height ?? c.model.layout.size(.open).height + 30)
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        g.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: 16 * scale, cornerHeight: 16 * scale, transform: nil)); g.clip()
        g.setFillColor(CGColor(srgbRed: 0.36, green: 0.42, blue: 0.5, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        g.draw(shot, in: CGRect(x: (w - shot.width) / 2, y: h - shot.height, width: shot.width, height: shot.height))
        guard let image = g.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        print("saved", name)
    }

    static func run(_ c: NotchController, into dir: URL) async {
        let m = c.model
        m.pause(true)
        try? await Task.sleep(for: .seconds(1))
        let chrome = AppIdentity(id: apps[0].id, name: apps[0].name), xcode = AppIdentity(id: apps[1].id, name: apps[1].name)
        m.history = History()
        for ago in 1..<60 {
            let trouble: Culprit? = (34...39).contains(ago) ? Culprit(app: xcode, resource: .cpu, value: 0.6, duration: 60) : ago < 4 ? Culprit(app: chrome, resource: .cpu, value: 0.31, duration: 60) : nil
            m.history.add(reading(calm: trouble?.app != chrome, seconds: 60), at: m.now - Double(ago) * 60, culprit: trouble)
        }
        func feed(_ seconds: Int) async {
            for _ in 0..<seconds {
                for (n, a) in apps.enumerated() {
                    for (i, p) in a.parts.enumerated() {
                        let key = ProcessKey(pid: Int32(pid(n, i)), started: 1), path = "/Applications/\(a.name).app/Contents/\(p.name)"
                        m.intros[key] = (path, Guide.introduce(LaunchDetails(path: path, arguments: [path] + p.arguments, key: key), app: AppIdentity(id: a.id, name: a.name), isMain: false))
                    }
                }
                m.receive(reading())
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // An app has to strain the Mac for 30 seconds before it counts, and the notch then speaks for a few.
        await feed(33)
        c.go(.surfacing); await feed(2); save(c, "surfacing", dir, height: 130)
        c.go(.open); m.pause(true); await feed(4); save(c, "open", dir)
        m.look(inside: chrome.id); await feed(3); save(c, "inside", dir)
        if let r = m.rows.first { m.meet(r); await feed(3); save(c, "meet", dir) } else { print("FAIL no processes") }
        m.meeting = nil; m.askToQuit(chrome); await feed(3); save(c, "quit", dir)
        if m.ask == nil { print("FAIL the quit question needs Chrome to be running") }
        m.ask = nil
    }
}
#endif
