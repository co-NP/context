// Renders the Context app icon and builds Support/AppIcon.icns.
//
//   swift scripts/make-icon.swift
//
// The artwork is drawn in code so it can be adjusted and regenerated.
import AppKit

let canvas: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func roundedRect(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func drawIcon() {
    // macOS icon grid: an 824 pt body centered on a 1024 pt canvas.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = roundedRect(body, 186)

    // Soft drop shadow under the body.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.28)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0x3D5BF0).setFill()
    bodyPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Background gradient, light at the top.
    NSGradient(colors: [color(0x4F8BFF), color(0x4A5EF2), color(0x6A3FD8)], atLocations: [0, 0.5, 1], colorSpace: .sRGB)!
        .draw(in: bodyPath, angle: -90)

    // Subtle top highlight.
    NSGraphicsContext.saveGraphicsState()
    bodyPath.addClip()
    NSGradient(starting: color(0xFFFFFF, 0.18), ending: color(0xFFFFFF, 0))!
        .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Three stacked cards: the workspace layers.
    let cardWidth: CGFloat = 560
    let cardHeight: CGFloat = 372
    let frontOrigin = NSPoint(x: (canvas - cardWidth) / 2, y: 236)

    let layers: [(scale: CGFloat, lift: CGFloat, alpha: CGFloat)] = [
        (0.76, 196, 0.28),
        (0.88, 102, 0.50),
    ]
    for layer in layers {
        let width = cardWidth * layer.scale
        let height = cardHeight * layer.scale
        let rect = NSRect(x: (canvas - width) / 2, y: frontOrigin.y + layer.lift + (cardHeight - height), width: width, height: height)
        color(0xFFFFFF, layer.alpha).setFill()
        roundedRect(rect, 52 * layer.scale).fill()
    }

    // Front card with a shadow.
    let front = NSRect(origin: frontOrigin, size: NSSize(width: cardWidth, height: cardHeight))
    NSGraphicsContext.saveGraphicsState()
    let cardShadow = NSShadow()
    cardShadow.shadowColor = color(0x1A1060, 0.35)
    cardShadow.shadowBlurRadius = 36
    cardShadow.shadowOffset = NSSize(width: 0, height: -14)
    cardShadow.set()
    color(0xFFFFFF).setFill()
    roundedRect(front, 52).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Resource rows: a colored marker and a line for each item.
    let markers: [UInt32] = [0x4A6CF7, 0x30C26B, 0xFF9F0A]
    let lineLengths: [CGFloat] = [300, 240, 270]
    let rowHeight: CGFloat = 40
    let rowGap: CGFloat = 50
    let left = front.minX + 64
    var y = front.maxY - 84 - rowHeight
    for (marker, length) in zip(markers, lineLengths) {
        color(marker).setFill()
        roundedRect(NSRect(x: left, y: y, width: rowHeight, height: rowHeight), 12).fill()
        color(0xC9D0E8).setFill()
        roundedRect(NSRect(x: left + rowHeight + 32, y: y + 10, width: length, height: 20), 10).fill()
        y -= rowHeight + rowGap
    }
}

func renderPNG(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: canvas, height: canvas)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    try renderPNG(size: points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try renderPNG(size: points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
try renderPNG(size: 1024).write(to: root.appendingPathComponent("Support/AppIcon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Support/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote Support/AppIcon.icns and Support/AppIcon.png")
