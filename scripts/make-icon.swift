// Draws the app icon. Run from the project folder: swift scripts/make-icon.swift
// Writes Resources/AppIcon.icns and docs/images/icon.png. Needed only when the drawing changes.
import AppKit

func icon(_ pixels: Int) -> Data {
    let g = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Drawn on Apple's 1024 grid, where the tile is 824 wide. y runs down.
    g.translateBy(x: 0, y: CGFloat(pixels)); g.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
    func dot(_ x: Double, _ y: Double, _ r: Double, _ c: CGColor) {
        g.setFillColor(c); g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func rgb(_ r: Double, _ gr: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r, green: gr, blue: b, alpha: 1) }
    let black = rgb(0, 0, 0), lit = rgb(0.949, 0.949, 0.949), red = rgb(1, 0.176, 0.176)
    g.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
    g.setFillColor(black); g.fillPath()

    let tiny = pixels <= 32, step = 225.0
    for row in 0..<3 { for column in 0..<3 where !(row == 1 && column == 2) {
        dot(512 + Double(column - 1) * step, 512 + Double(row - 1) * step, tiny ? 80 : 74, lit)
    } }
    dot(512 + step, 512, tiny ? 124 : 111, red)
    // Eyes turn to smudges below 32 pixels.
    if pixels > 16 { for side in [-1.0, 1.0] { dot(512 + step + side * (tiny ? 42 : 37), 502, tiny ? 27 : 20, black) } }
    return NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try icon(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try icon(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"])
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
guard tool.terminationStatus == 0 else { exit(1) }
try icon(512).write(to: URL(fileURLWithPath: "docs/images/icon.png"))
print("Wrote Resources/AppIcon.icns and docs/images/icon.png")
