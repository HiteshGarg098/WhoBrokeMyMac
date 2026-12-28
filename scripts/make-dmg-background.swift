// Draws the installer window's picture and makes its settings shortcut. scripts/make-dmg.sh runs it.
// Usage: swift scripts/make-dmg-background.swift <folder>   (writes 1x.png, 2x.png and "Privacy & Security.inetloc" there)
// The window is 800 by 590 points. Finder puts the app at 230,176, Applications at 570,176 and the shortcut at 698,386.
import AppKit

let W = 800.0, H = 590.0, folder = URL(fileURLWithPath: CommandLine.arguments[1])
/// Draws with y running down, as it does in Finder.
func picture(_ width: Double, _ height: Double, _ scale: Double, _ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    context.translateBy(x: 0, y: height); context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw()
    return rep
}

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
}
/// Text between asterisks is bold and brighter.
func text(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ c: NSColor, bold: NSFont.Weight = .semibold, strong: NSColor? = nil, centred: Bool = false) {
    let line = NSMutableAttributedString()
    for (i, part) in s.components(separatedBy: "*").enumerated() {
        let heavy = i % 2 == 1
        line.append(NSAttributedString(string: part, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: heavy || strong == nil ? bold : .regular),
            .foregroundColor: heavy ? (strong ?? c) : c]))
    }
    line.draw(at: NSPoint(x: centred ? x - line.size().width / 2 : x, y: y))
}

func dot(_ x: Double, _ y: Double, _ r: Double, _ c: NSColor) { c.setFill(); NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill() }
let ink = color(0x17181A), red = color(0xFF2D2D), lit = color(0xF2F2F2), dim = color(0xB4B4B8)

func window() {
color(0xECEDF1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
text("Drag WhoBrokeMyMac to Applications", W / 2, 34, 27, color(0x17181A), bold: .bold, centred: true)

// A row of dots from the app to the folder, ending in a red arrowhead.
for i in 0..<9 { dot(340 + Double(i) * 12, 176, 4, ink) }
for (x, y) in [(0, 0), (-1, -1), (-1, 0), (-1, 1), (-2, -2), (-2, 2)] { dot(460 + Double(x) * 12, 176 + Double(y) * 12, 4.6, red) }

NSColor.black.setFill()
NSBezierPath(roundedRect: NSRect(x: 32, y: 284, width: 566, height: 262), xRadius: 26, yRadius: 26).fill()
text("The first time you open it, macOS will block it", 58, 304, 19, lit, bold: .bold)
text("We haven’t joined Apple’s paid Developer Program yet, so Apple hasn’t", 58, 334, 14, dim, strong: lit)
text("checked this beta. If you trust it, allow it once:", 58, 353, 14, dim, strong: lit)
for (i, step) in ["Dragged it across? Double-click *Applications* above and open\nWhoBrokeMyMac. When macOS stops it, click *Done*.",
                  "Double-click *Privacy & Security* on the right, then scroll down.",
                  "Click *Open Anyway* beside WhoBrokeMyMac, and confirm."].enumerated() {
    let y = [390.0, 446, 490][i]
    dot(71, y + 10, 13, i == 2 ? red : color(0x2C2C2E))
    text("\(i + 1)", 71, y + 1, 14, i == 2 ? .black : lit, bold: .bold, centred: true)
    for (n, line) in step.components(separatedBy: "\n").enumerated() { text(line, 96, y + Double(n) * 20, 15, dim, strong: lit) }
}
}
for scale in [1.0, 2.0] {
    try picture(W, H, scale, window).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(Int(scale))x.png"))
}

// The shortcut opens System Settings at Privacy & Security. Its icon is a padlock in dots.
let lock = ["..###..", ".#...#.", ".#...#.", "#######", "#######", "###r###", "#######", "#######"]
let icon = NSImage(size: NSSize(width: 512, height: 512))
icon.addRepresentation(picture(512, 512, 1) {
    NSColor.black.setFill()
    NSBezierPath(roundedRect: NSRect(x: 50, y: 50, width: 412, height: 412), xRadius: 92, yRadius: 92).fill()
    for (y, row) in lock.enumerated() { for (x, c) in row.enumerated() where c != "." {
        dot(256 + Double(x - 3) * 38, 256 + (Double(y) - 3.5) * 38, 16, c == "r" ? red : lit)
    } }
})
let shortcut = folder.appendingPathComponent("Privacy & Security.inetloc")
let link = ["URL": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security"]
try PropertyListSerialization.data(fromPropertyList: link, format: .xml, options: 0).write(to: shortcut)
guard NSWorkspace.shared.setIcon(icon, forFile: shortcut.path) else { print("Couldn't set the shortcut's icon."); exit(1) }
try FileManager.default.setAttributes([.extensionHidden: true], ofItemAtPath: shortcut.path)
