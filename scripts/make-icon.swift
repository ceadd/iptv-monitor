// Generates Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

let out = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: out)
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 rounded square, centered.
    let inset = s * 100 / 1024
    let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    ctx.addPath(bg); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(bg); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(srgbRed: 0.31, green: 0.55, blue: 1, alpha: 1).cgColor,
                                   NSColor(srgbRed: 0.11, green: 0.30, blue: 0.85, alpha: 1).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])

    // TV screen
    let w = rect.width
    let screen = CGRect(x: rect.minX + w * 0.17, y: rect.minY + w * 0.30, width: w * 0.66, height: w * 0.46)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(w * 0.05)
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: w * 0.07, cornerHeight: w * 0.07, transform: nil))
    ctx.strokePath()
    // Stand
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: rect.midX - w * 0.14, y: rect.minY + w * 0.19))
    ctx.addLine(to: CGPoint(x: rect.midX + w * 0.14, y: rect.minY + w * 0.19))
    ctx.strokePath()
    // Pulse line
    ctx.setLineWidth(w * 0.045)
    ctx.setLineJoin(.round)
    let y = screen.midY, x0 = screen.minX + w * 0.08, x1 = screen.maxX - w * 0.08
    let pts: [CGPoint] = [
        CGPoint(x: x0, y: y), CGPoint(x: x0 + (x1 - x0) * 0.30, y: y),
        CGPoint(x: x0 + (x1 - x0) * 0.42, y: y + w * 0.12), CGPoint(x: x0 + (x1 - x0) * 0.56, y: y - w * 0.12),
        CGPoint(x: x0 + (x1 - x0) * 0.68, y: y), CGPoint(x: x1, y: y)]
    ctx.addLines(between: pts)
    ctx.setStrokeColor(NSColor(srgbRed: 0.55, green: 1, blue: 0.7, alpha: 1).cgColor)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", out.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: out)
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
