// Draws AppIcon.icns: a dark squircle with a mini Core75 whose keys glow in a rainbow wave.
// Run: swift make-icon.swift  (writes AppIcon.icns next to it)
import AppKit

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // macOS icon grid: 824/1024 body with a soft drop shadow.
    let inset = s * 100 / 1024, body = NSRect(x: inset, y: inset * 1.1, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.35); shadow.shadowBlurRadius = s * 0.03; shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.set()
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.11, blue: 0.16, alpha: 1), ending: NSColor(srgbRed: 0.03, green: 0.035, blue: 0.05, alpha: 1))!.draw(in: shape, angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // 5 rows x 8 keys, plus a space bar, lit by a diagonal rainbow wave.
    let cols = 8, rows = 5, pad = body.width * 0.13, gap = body.width * 0.022
    let kw = (body.width - 2 * pad - CGFloat(cols - 1) * gap) / CGFloat(cols)
    let top = body.midY + (CGFloat(rows + 1) * kw + CGFloat(rows) * gap) / 2
    for r in 0...rows {
        let spans: [(Int, Int)] = r == rows ? [(0, 2), (2, 4), (6, 2)] : (0..<cols).map { ($0, 1) }
        for (c, w) in spans {
            let x = body.minX + pad + CGFloat(c) * (kw + gap), y = top - CGFloat(r + 1) * kw - CGFloat(r) * gap
            let rect = NSRect(x: x, y: y, width: kw * CGFloat(w) + gap * CGFloat(w - 1), height: kw)
            let t = (CGFloat(c) + CGFloat(w) / 2) / CGFloat(cols)
            let wave = 0.8 + 0.2 * sin((t * 2.2 + CGFloat(r) * 0.18) * .pi)
            let hue = (0.98 - t * 0.78 + CGFloat(r) * 0.03).truncatingRemainder(dividingBy: 1)
            let glow = NSColor(hue: hue, saturation: 0.85, brightness: wave, alpha: 1)
            let key = NSBezierPath(roundedRect: rect, xRadius: kw * 0.2, yRadius: kw * 0.2)
            NSGraphicsContext.saveGraphicsState()
            let g = NSShadow(); g.shadowColor = glow.withAlphaComponent(0.8); g.shadowBlurRadius = kw * 0.45; g.set()
            NSGradient(starting: glow, ending: glow.blended(withFraction: 0.35, of: .white)!)!.draw(in: key, angle: 90)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", dir.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try! draw(1024).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-preview.png"))
print("Wrote AppIcon.icns")
