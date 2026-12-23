// Draws the app icon: swift scripts/icon.swift
// A drafting compass that stands as an A: a needle on one leg, a pencil on the other. Writes the icons of both apps, the docs' icon.png
// and docs/images/mark.svg (the same drawing without its tile, for amber backgrounds).
import AppKit

let ink = "#1a1305", amber = "#f0a63a", paper = "#f6f1e6"

/// On a 1024-point canvas, 512 its middle. Each leg is drawn hanging straight down from the hinge, then turned outwards.
struct Compass {
    var leg = 90, pencil = 72, bar = 52, hinge = 84, hole = 30, handle = 54, lead = 40

    /// 32 pixels and less: heavier, without the details that would blur.
    static func at(_ px: Int) -> Compass {
        if px > 32 { return Compass() }
        if px > 16 { return Compass(leg: 104, pencil: 96, bar: 64, hinge: 92, hole: 32, handle: 64, lead: 0) }
        return Compass(leg: 112, pencil: 128, bar: 64, hinge: 84, hole: 0, handle: 76, lead: 0)
    }
}

func mark(_ c: Compass) -> String {
    let y = 316, joint = y + 318, tip = y + 566, half = c.leg / 2, p = c.pencil / 2, cone = tip - 124
    let lead = p * c.lead / 124
    return """
    <path d="M\(512 - half) \(y)H\(512 + half)V\(joint)L512 \(tip)L\(512 - half) \(joint)Z" transform="rotate(23 512 \(y))" fill="\(ink)"/>
    <g transform="rotate(-23 512 \(y))">
    <path d="M\(512 - p) \(joint - 10)H\(512 + p)V\(cone)L512 \(tip)L\(512 - p) \(cone)Z" fill="\(paper)"/>
    <path d="M\(512 - lead) \(tip - c.lead)H\(512 + lead)L512 \(tip)ZM\(512 - half) \(y)H\(512 + half)V\(joint)H\(512 - half)Z" fill="\(ink)"/>
    </g>
    <path d="M400 \(632 - c.bar)H594V632H400ZM\(512 - c.handle / 2) 166H\(512 + c.handle / 2)V\(y)H\(512 - c.handle / 2)Z" fill="\(ink)"/>
    <circle cx="512" cy="\(y)" r="\(c.hinge)" fill="\(ink)"/>
    \(c.hole > 0 ? "<circle cx=\"512\" cy=\"\(y)\" r=\"\(c.hole)\" fill=\"\(amber)\"/>" : "")
    """
}

func svg(_ body: String, box: String = "0 0 1024 1024") -> String {
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(box)\">\n\(body)\n</svg>\n"
}

func png(_ px: Int) -> Data {
    let tile = "<rect x=\"100\" y=\"100\" width=\"824\" height=\"824\" rx=\"185\" fill=\"\(amber)\"/>"
    let image = NSImage(data: Data(svg(tile + mark(.at(px))).utf8))!
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

/// A Windows .ico: a directory of entries, then the PNGs themselves.
func ico(_ sizes: [Int]) -> Data {
    func le(_ n: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(n >> ($0 * 8) & 0xFF) } }
    let images = sizes.map(png)
    var out = Data(le(0, 2) + le(1, 2) + le(sizes.count, 2)), offset = 6 + 16 * sizes.count
    for (size, image) in zip(sizes, images) {
        out += le(size % 256, 1) + le(size % 256, 1) + le(0, 2) + le(1, 2) + le(32, 2) + le(image.count, 4) + le(offset, 4)
        offset += image.count
    }
    return images.reduce(out, +)
}

func write(_ data: Data, _ path: String) throws { try data.write(to: URL(fileURLWithPath: path)) }

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let p = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "assets/AppIcon.icns"])
p.waitUntilExit()
try FileManager.default.removeItem(at: set)
guard p.terminationStatus == 0 else { exit(p.terminationStatus) }

let windows = "windows/src-tauri/icons/"
try write(Data(contentsOf: URL(fileURLWithPath: "assets/AppIcon.icns")), windows + "icon.icns")
try write(png(32), windows + "32x32.png")
try write(png(128), windows + "128x128.png")
try write(ico([16, 24, 32, 48, 64, 256]), windows + "icon.ico")
try write(png(256), "docs/images/icon.png")
try write(Data(svg(mark(Compass()), box: "262 156 500 690").utf8), "docs/images/mark.svg")
