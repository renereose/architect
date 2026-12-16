// Draws the placeholder app icon, a drafting compass that reads as an A: swift scripts/icon.swift
// Writes assets/AppIcon.icns. To replace it, put a real AppIcon.icns there and delete this file.
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Drawn on a 1024-point canvas with Apple's 100-point margin, then scaled.
func png(_ px: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
    c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [color(0x232C3A), color(0x0D1117)] as CFArray, locations: nil)!,
                         start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    if px >= 128 {  // blueprint grid, only noise when small
        c.setStrokeColor(color(0x6AA9FF, 0.10)); c.setLineWidth(3)
        for i in 1..<8 {
            let p = 100 + CGFloat(i) * 103
            c.move(to: CGPoint(x: p, y: 100)); c.addLine(to: CGPoint(x: p, y: 924))
            c.move(to: CGPoint(x: 100, y: p)); c.addLine(to: CGPoint(x: 924, y: p))
        }
        c.strokePath()
    }
    c.setLineCap(.round)
    let top = CGPoint(x: 512, y: 700)
    // The arc the compass draws is the crossbar of the A.
    c.setStrokeColor(color(0xE6E8EC)); c.setLineWidth(44)
    c.addArc(center: top, radius: 290, startAngle: -.pi / 2 - 0.62, endAngle: -.pi / 2 + 0.62, clockwise: false)
    c.strokePath()
    c.setStrokeColor(color(0xF0A53A)); c.setLineWidth(72)
    for x in [300.0, 724.0] { c.move(to: top); c.addLine(to: CGPoint(x: x, y: 262)) }
    c.move(to: top); c.addLine(to: CGPoint(x: 512, y: 800))
    c.strokePath()
    c.setFillColor(color(0xF0A53A)); c.fillEllipse(in: CGRect(x: 432, y: 620, width: 160, height: 160))
    c.setFillColor(color(0x0D1117)); c.fillEllipse(in: CGRect(x: 478, y: 666, width: 68, height: 68))
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let p = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "assets/AppIcon.icns"])
p.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
