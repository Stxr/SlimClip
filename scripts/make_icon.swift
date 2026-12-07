import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift make_icon.swift <output_png_1024>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024
let rect = CGRect(x: 0, y: 0, width: size, height: size)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fatalError("Failed to create bitmap")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon safe inset & rounded squircle
let iconRect = rect.insetBy(dx: 92, dy: 92)
let radius: CGFloat = 195
let bgPath = CGPath(roundedRect: iconRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor.black.withAlphaComponent(0.28).cgColor)
ctx.addPath(bgPath)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.restoreGState()

// Rich indigo-to-cyan gradient background
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()
let colorSpace = CGColorSpaceCreateDeviceRGB()
let colors = [
    NSColor(calibratedRed: 0.11, green: 0.22, blue: 0.56, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.08, green: 0.45, blue: 0.78, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.10, green: 0.68, blue: 0.76, alpha: 1.0).cgColor
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: iconRect.minX, y: iconRect.maxY),
        end: CGPoint(x: iconRect.maxX, y: iconRect.minY),
        options: []
    )
}

// Subtle inner top highlight
ctx.addPath(bgPath)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

// Stylized film frame in center
let frameRect = CGRect(x: 245, y: 310, width: 534, height: 390)
let framePath = CGPath(roundedRect: frameRect, cornerWidth: 48, cornerHeight: 48, transform: nil)
ctx.saveGState()
ctx.addPath(framePath)
ctx.setFillColor(NSColor.white.withAlphaComponent(0.16).cgColor)
ctx.fillPath()
ctx.addPath(framePath)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
ctx.setLineWidth(20)
ctx.strokePath()
ctx.restoreGState()

// Inward compression chevrons (left & right arrows pointing inward)
func drawChevron(tipX: CGFloat, centerY: CGFloat, pointingRight: Bool) {
    let dir: CGFloat = pointingRight ? -1 : 1
    let p = CGMutablePath()
    p.move(to: CGPoint(x: tipX + dir * 72, y: centerY + 68))
    p.addLine(to: CGPoint(x: tipX, y: centerY))
    p.addLine(to: CGPoint(x: tipX + dir * 72, y: centerY - 68))
    ctx.saveGState()
    ctx.addPath(p)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(28)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

drawChevron(tipX: 430, centerY: 505, pointingRight: true)
drawChevron(tipX: 594, centerY: 505, pointingRight: false)

// Subtle "4K" pill badge at bottom center
let pillRect = CGRect(x: 412, y: 170, width: 200, height: 84)
let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 42, cornerHeight: 42, transform: nil)
ctx.saveGState()
ctx.addPath(pillPath)
ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
ctx.fillPath()
ctx.restoreGState()

let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 48, weight: .heavy),
    .foregroundColor: NSColor(calibratedRed: 0.08, green: 0.36, blue: 0.68, alpha: 1.0)
]
let label = NSAttributedString(string: "4K", attributes: attrs)
let textSize = label.size()
label.draw(at: CGPoint(
    x: pillRect.midX - textSize.width / 2,
    y: pillRect.midY - textSize.height / 2 + 1
))

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}
try png.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG at \(outputPath)")
