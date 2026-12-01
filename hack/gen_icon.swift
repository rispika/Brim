#!/usr/bin/env swift
// Generates Brim's macOS AppIcon.icns directly with CoreGraphics.
// Usage: swift hack/gen_icon.swift <output-icns-path>

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("usage: swift hack/gen_icon.swift <output.icns>\n", stderr)
    exit(2)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("brim-icon-\(UUID().uuidString).iconset", isDirectory: true)

try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

func renderIcon(pixels: Int) -> NSImage {
    let s = CGFloat(pixels)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocusFlipped(false)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        fatalError("No CGContext")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Apple macOS HIG icon grid: 824x824 rounded squircle centered in 1024x1024
    let inset = s * (100.0 / 1024.0)
    let cardRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let cardRadius = cardRect.width * 0.2237
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.032,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.14, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Anodized dark graphite gradient body
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1.0),
            CGColor(red: 0.09, green: 0.105, blue: 0.125, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.midX, y: cardRect.minY),
        options: []
    )

    // Subtle inner rim highlight
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.12))
    ctx.setLineWidth(max(1.0, s * 0.006))
    ctx.strokePath()

    // Precision circular energy gauge ("Brim" fill to 80% with crisp limit tick)
    let center = CGPoint(x: cardRect.midX, y: cardRect.midY)
    let gaugeRadius = cardRect.width * 0.315
    let strokeWidth = cardRect.width * 0.092

    // Recessed track ring
    ctx.saveGState()
    ctx.addArc(center: center, radius: gaugeRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.11))
    ctx.setLineWidth(strokeWidth)
    ctx.strokePath()
    ctx.restoreGState()

    // 80% arc (starting from 12 o'clock clockwise -> 288 degrees)
    let startAngle = CGFloat.pi / 2.0
    let endAngle = startAngle - (.pi * 2.0 * 0.80)
    ctx.saveGState()
    let arcPath = CGMutablePath()
    arcPath.addArc(center: center, radius: gaugeRadius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
    let strokedArc = arcPath.copy(strokingWithWidth: strokeWidth, lineCap: .round, lineJoin: .round, miterLimit: 2)
    ctx.addPath(strokedArc)
    ctx.clip()

    let arcGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.18, green: 0.84, blue: 0.62, alpha: 1.0),
            CGColor(red: 0.12, green: 0.72, blue: 0.84, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        arcGradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Crisp "brim" limit marker cap at the 80% point
    let tickX = center.x + cos(endAngle) * gaugeRadius
    let tickY = center.y + sin(endAngle) * gaugeRadius
    let dotRadius = strokeWidth * 0.24
    ctx.saveGState()
    ctx.setFillColor(CGColor(red: 0.97, green: 0.99, blue: 1.0, alpha: 0.95))
    ctx.fillEllipse(in: CGRect(x: tickX - dotRadius, y: tickY - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
    ctx.restoreGState()

    // Center minimal precision bolt glyph
    let boltScale = cardRect.width * 0.18
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: center.x + boltScale * 0.14, y: center.y + boltScale * 0.88))
    bolt.addLine(to: CGPoint(x: center.x - boltScale * 0.56, y: center.y - boltScale * 0.06))
    bolt.addLine(to: CGPoint(x: center.x - boltScale * 0.04, y: center.y - boltScale * 0.06))
    bolt.addLine(to: CGPoint(x: center.x - boltScale * 0.16, y: center.y - boltScale * 0.88))
    bolt.addLine(to: CGPoint(x: center.x + boltScale * 0.56, y: center.y + boltScale * 0.08))
    bolt.addLine(to: CGPoint(x: center.x + boltScale * 0.04, y: center.y + boltScale * 0.08))
    bolt.closeSubpath()

    ctx.saveGState()
    ctx.addPath(bolt)
    ctx.setFillColor(CGColor(red: 0.94, green: 0.97, blue: 0.98, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState()
    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Cannot allocate bitmap")
    }
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    try png.write(to: url)
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in entries {
    let img = renderIcon(pixels: px)
    try savePNG(img, pixels: px, to: tempDir.appendingPathComponent(name))
}

try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempDir.path, "-o", outputURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated \(outputURL.path)")
