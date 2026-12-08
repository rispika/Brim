#!/usr/bin/env swift
// Generates Brim's macOS AppIcon.icns (and optional PNG) directly with CoreGraphics.
// Usage: swift hack/gen_icon.swift <output-icns-path> [<output-png-path> [png-pixels]]
//       swift hack/gen_icon.swift --variant dark|tinted <output-icns-path> [<output-png-path> [png-pixels]]
//
// Brim 2.0 icon: an anodized precision dial. The mainring sweeps clockwise from 12 o'clock to
// 80% (288 degrees) and ends at a milled limiter stop, so the icon reads as “charge to the right
// edge, no further” rather than as a neon battery. Three variants ship: Default (anodized
// silver), Dark (deep-space titanium) and Tinted (flat translucent glass for macOS 26 tinting).

import AppKit
import CoreGraphics
import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())
var variant = "default"
if arguments.count >= 2, arguments[0] == "--variant" {
    variant = arguments[1]
    arguments.removeFirst(2)
}

guard arguments.count >= 1 && arguments.count <= 3 else {
    fputs("usage: swift hack/gen_icon.swift [--variant default|dark|tinted] <output.icns> [<output.png> [png-pixels]]\n", stderr)
    exit(2)
}

let outputURL = URL(fileURLWithPath: arguments[0])
let pngOutputURL: URL? = arguments.count >= 2 ? URL(fileURLWithPath: arguments[1]) : nil
let pngPixels: Int = arguments.count == 3 ? (Int(arguments[2]) ?? 512) : 512

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("brim-icon-\(UUID().uuidString).iconset", isDirectory: true)

try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

func squirclePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    let maxR = min(rect.width, rect.height) / 3.06
    let r = max(0.5, min(cornerRadius, maxR))

    // Exact 3-segment continuous corner multipliers (zero curvature at edge tangency)
    let p0 = r * 1.52866483
    let c1 = r * 1.08849323
    let c2 = r * 0.86840689
    let p1x = r * 0.63149399
    let p1y = r * 0.07491176
    let c3x = r * 0.37282392
    let c3y = r * 0.16906013

    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY

    let path = CGMutablePath()
    path.move(to: CGPoint(x: minX + p0, y: minY))
    path.addLine(to: CGPoint(x: maxX - p0, y: minY))

    // Bottom-right corner
    path.addCurve(
        to: CGPoint(x: maxX - p1x, y: minY + p1y),
        control1: CGPoint(x: maxX - c1, y: minY),
        control2: CGPoint(x: maxX - c2, y: minY)
    )
    path.addCurve(
        to: CGPoint(x: maxX - p1y, y: minY + p1x),
        control1: CGPoint(x: maxX - c3x, y: minY + c3y),
        control2: CGPoint(x: maxX - c3y, y: minY + c3x)
    )
    path.addCurve(
        to: CGPoint(x: maxX, y: minY + p0),
        control1: CGPoint(x: maxX, y: minY + c2),
        control2: CGPoint(x: maxX, y: minY + c1)
    )

    // Right edge -> top-right corner
    path.addLine(to: CGPoint(x: maxX, y: maxY - p0))
    path.addCurve(
        to: CGPoint(x: maxX - p1y, y: maxY - p1x),
        control1: CGPoint(x: maxX, y: maxY - c1),
        control2: CGPoint(x: maxX, y: maxY - c2)
    )
    path.addCurve(
        to: CGPoint(x: maxX - p1x, y: maxY - p1y),
        control1: CGPoint(x: maxX - c3y, y: maxY - c3x),
        control2: CGPoint(x: maxX - c3x, y: maxY - c3y)
    )
    path.addCurve(
        to: CGPoint(x: maxX - p0, y: maxY),
        control1: CGPoint(x: maxX - c2, y: maxY),
        control2: CGPoint(x: maxX - c1, y: maxY)
    )

    // Top edge -> top-left corner
    path.addLine(to: CGPoint(x: minX + p0, y: maxY))
    path.addCurve(
        to: CGPoint(x: minX + p1x, y: maxY - p1y),
        control1: CGPoint(x: minX + c1, y: maxY),
        control2: CGPoint(x: minX + c2, y: maxY)
    )
    path.addCurve(
        to: CGPoint(x: minX + p1y, y: maxY - p1x),
        control1: CGPoint(x: minX + c3x, y: maxY - c3y),
        control2: CGPoint(x: minX + c3y, y: maxY - c3x)
    )
    path.addCurve(
        to: CGPoint(x: minX, y: maxY - p0),
        control1: CGPoint(x: minX, y: maxY - c2),
        control2: CGPoint(x: minX, y: maxY - c1)
    )

    // Left edge -> bottom-left corner
    path.addLine(to: CGPoint(x: minX, y: minY + p0))
    path.addCurve(
        to: CGPoint(x: minX + p1y, y: minY + p1x),
        control1: CGPoint(x: minX, y: minY + c1),
        control2: CGPoint(x: minX, y: minY + c2)
    )
    path.addCurve(
        to: CGPoint(x: minX + p1x, y: minY + p1y),
        control1: CGPoint(x: minX + c3y, y: minY + c3x),
        control2: CGPoint(x: minX + c3x, y: minY + c3y)
    )
    path.addCurve(
        to: CGPoint(x: minX + p0, y: minY),
        control1: CGPoint(x: minX + c2, y: minY),
        control2: CGPoint(x: minX + c1, y: minY)
    )

    path.closeSubpath()
    return path
}

/// Draws a two-pass Fresnel inner specular rim clipped strictly inside `shapePath`.
// MARK: - Palette

struct Palette {
    let baseTop: CGColor
    let baseBottom: CGColor
    let plateRadius: CGFloat          // dial plate, as a fraction of the squircle
    let groove: CGColor
    let arcStart: CGColor
    let arcEnd: CGColor
    let tick: CGColor
    let bolt: CGColor
    let boltShadow: CGColor
    let insetTop: CGColor
    let insetBottom: CGColor
    let shear: CGColor

    static func named(_ variant: String) -> Palette {
        switch variant {
        case "dark":
            return Palette(
                baseTop: CGColor(red: 0.166, green: 0.180, blue: 0.216, alpha: 1),
                baseBottom: CGColor(red: 0.066, green: 0.078, blue: 0.102, alpha: 1),
                plateRadius: 0.395,
                groove: CGColor(red: 1, green: 1, blue: 1, alpha: 0.055),
                arcStart: CGColor(red: 0.945, green: 0.957, blue: 0.973, alpha: 1),
                arcEnd: CGColor(red: 0.760, green: 0.792, blue: 0.831, alpha: 1),
                tick: CGColor(red: 1, green: 1, blue: 1, alpha: 0.30),
                bolt: CGColor(red: 0.976, green: 0.984, blue: 0.996, alpha: 1),
                boltShadow: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34),
                insetTop: CGColor(red: 1, green: 1, blue: 1, alpha: 0.10),
                insetBottom: CGColor(red: 0, green: 0, blue: 0, alpha: 0.26),
                shear: CGColor(red: 1, green: 1, blue: 1, alpha: 0.16)
            )
        case "tinted":
            return Palette(
                baseTop: CGColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 0.92),
                baseBottom: CGColor(red: 0.84, green: 0.87, blue: 0.91, alpha: 0.92),
                plateRadius: 0.395,
                groove: CGColor(red: 0, green: 0, blue: 0, alpha: 0.10),
                arcStart: CGColor(red: 0.20, green: 0.23, blue: 0.28, alpha: 1),
                arcEnd: CGColor(red: 0.34, green: 0.38, blue: 0.45, alpha: 1),
                tick: CGColor(red: 0, green: 0, blue: 0, alpha: 0.26),
                bolt: CGColor(red: 0.22, green: 0.25, blue: 0.31, alpha: 1),
                boltShadow: CGColor(red: 0, green: 0, blue: 0, alpha: 0.10),
                insetTop: CGColor(red: 1, green: 1, blue: 1, alpha: 0.55),
                insetBottom: CGColor(red: 0, green: 0, blue: 0, alpha: 0.06),
                shear: CGColor(red: 1, green: 1, blue: 1, alpha: 0.42)
            )
        default:
            return Palette(
                baseTop: CGColor(red: 0.973, green: 0.980, blue: 0.988, alpha: 1),
                baseBottom: CGColor(red: 0.847, green: 0.882, blue: 0.925, alpha: 1),
                plateRadius: 0.395,
                groove: CGColor(red: 0.396, green: 0.451, blue: 0.522, alpha: 0.10),
                arcStart: CGColor(red: 0.180, green: 0.800, blue: 0.361, alpha: 1),
                arcEnd: CGColor(red: 0.086, green: 0.588, blue: 0.239, alpha: 1),
                tick: CGColor(red: 0.290, green: 0.341, blue: 0.416, alpha: 0.30),
                bolt: CGColor(red: 0.086, green: 0.114, blue: 0.169, alpha: 1),
                boltShadow: CGColor(red: 1, green: 1, blue: 1, alpha: 0.72),
                insetTop: CGColor(red: 1, green: 1, blue: 1, alpha: 0.72),
                insetBottom: CGColor(red: 0.53, green: 0.58, blue: 0.65, alpha: 0.24),
                shear: CGColor(red: 1, green: 1, blue: 1, alpha: 0.86)
            )
        }
    }
}

private let palette = Palette.named(variant)
private let colorSpace = CGColorSpaceCreateDeviceRGB()

// MARK: - Bolt path

/// A milled lightning bolt with a flat top edge; drawn as a polygon so it stays crisp at 16 px.
func boltPath(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
    path.move(to: CGPoint(x: x + w * 0.62, y: y + h))
    path.addLine(to: CGPoint(x: x + w * 0.16, y: y + h * 0.47))
    path.addLine(to: CGPoint(x: x + w * 0.43, y: y + h * 0.47))
    path.addLine(to: CGPoint(x: x + w * 0.38, y: y))
    path.addLine(to: CGPoint(x: x + w * 0.84, y: y + h * 0.53))
    path.addLine(to: CGPoint(x: x + w * 0.57, y: y + h * 0.53))
    path.closeSubpath()
    return path
}

func renderIcon(pixels: Int) -> NSImage {
    let s = CGFloat(pixels)
    let isSmall = pixels <= 32
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocusFlipped(false)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        fatalError("No CGContext")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Apple macOS HIG icon grid: 824x824 squircle centered in a 1024x1024 canvas.
    let inset = s * (100.0 / 1024.0)
    let cardRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let cardRadius = cardRect.width * 0.2237
    let cardPath = squirclePath(in: cardRect, cornerRadius: cardRadius)
    let center = CGPoint(x: cardRect.midX, y: cardRect.midY)

    if !isSmall {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012),
                      blur: s * 0.030,
                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.20))
        ctx.addPath(cardPath)
        ctx.setFillColor(palette.baseBottom)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Base plate
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()
    let base = CGGradient(colorsSpace: colorSpace,
                          colors: [palette.baseTop, palette.baseBottom] as CFArray,
                          locations: [0.0, 1.0])!
    ctx.drawLinearGradient(base,
                           start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
                           end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
                           options: [])
    // Anodized micro-shear across the top-left corner
    if !isSmall {
        let shear = CGGradient(colorsSpace: colorSpace,
                               colors: [palette.shear, CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                               locations: [0.0, 1.0])!
        ctx.drawLinearGradient(shear,
                               start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
                               end: CGPoint(x: cardRect.midX, y: cardRect.midY),
                               options: [.drawsAfterEndLocation])
    }
    ctx.restoreGState()

    // Inner dial plate
    let plateRadius = cardRect.width * palette.plateRadius
    let plateRect = CGRect(x: center.x - plateRadius, y: center.y - plateRadius,
                            width: plateRadius * 2, height: plateRadius * 2)
    let plate = CGGradient(colorsSpace: colorSpace,
                           colors: [palette.insetTop, palette.insetBottom] as CFArray,
                           locations: [0.0, 1.0])!
    ctx.saveGState()
    ctx.addEllipse(in: plateRect)
    ctx.clip()
    ctx.drawLinearGradient(plate,
                           start: CGPoint(x: plateRect.minX, y: plateRect.maxY),
                           end: CGPoint(x: plateRect.maxX, y: plateRect.minY),
                           options: [])
    ctx.restoreGState()

    // Milled tick marks every 15 degrees, longer at the quarters
    let tickOuter = plateRadius * 0.985
    let tickInner = plateRadius * (isSmall ? 0.82 : 0.86)
    ctx.setStrokeColor(palette.tick)
    ctx.setLineWidth(max(1, s * (isSmall ? 0.010 : 0.0062)))
    ctx.setLineCap(.round)
    for index in 0..<24 {
        let angle = CGFloat(index) * (.pi * 2 / 24)
        let major = index % 6 == 0
        let inner = major ? tickOuter - (tickOuter - tickInner) * 1.35 : tickInner
        let start = CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner)
        let end = CGPoint(x: center.x + cos(angle) * tickOuter, y: center.y + sin(angle) * tickOuter)
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()
    }

    // The charge arc: 12 o'clock clockwise to 80% (288 degrees), ending at a milled stop
    let arcRadius = plateRadius * 0.70
    let arcWidth = max(1.5, s * (isSmall ? 0.075 : 0.052))
    let startAngle = CGFloat.pi / 2
    let endAngle = startAngle - CGFloat.pi * 2 * 0.80
    ctx.setStrokeColor(palette.groove)
    ctx.setLineWidth(arcWidth)
    ctx.setLineCap(.round)
    ctx.addArc(center: center, radius: arcRadius, startAngle: startAngle, endAngle: endAngle,
               clockwise: true)
    ctx.strokePath()

    let arc = CGGradient(colorsSpace: colorSpace,
                         colors: [palette.arcStart, palette.arcEnd] as CFArray,
                         locations: [0.0, 1.0])!
    ctx.saveGState()
    ctx.addArc(center: center, radius: arcRadius, startAngle: startAngle, endAngle: endAngle,
               clockwise: true)
    ctx.setLineWidth(arcWidth)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(arc,
                           start: CGPoint(x: center.x - arcRadius, y: center.y + arcRadius),
                           end: CGPoint(x: center.x + arcRadius, y: center.y - arcRadius),
                           options: [])
    ctx.restoreGState()

    // Limiter stop where the arc ends
    let stopAngle = endAngle
    let stopCenter = CGPoint(x: center.x + cos(stopAngle) * arcRadius,
                              y: center.y + sin(stopAngle) * arcRadius)
    let stopRadius = arcWidth * 0.62
    ctx.setFillColor(palette.arcEnd)
    ctx.addEllipse(in: CGRect(x: stopCenter.x - stopRadius, y: stopCenter.y - stopRadius,
                               width: stopRadius * 2, height: stopRadius * 2))
    ctx.fillPath()

    // Centered bolt
    let boltSize = plateRadius * (isSmall ? 0.86 : 0.72)
    let boltRect = CGRect(x: center.x - boltSize / 2, y: center.y - boltSize / 2,
                          width: boltSize, height: boltSize * 1.06)
    let bolt = boltPath(in: boltRect)
    if !isSmall {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: s * 0.004),
                      blur: s * 0.008,
                      color: palette.boltShadow)
        ctx.addPath(bolt)
        ctx.setFillColor(palette.bolt)
        ctx.fillPath()
        ctx.restoreGState()
    } else {
        ctx.addPath(bolt)
        ctx.setFillColor(palette.bolt)
        ctx.fillPath()
    }

    // Specular rim on the outer squircle
    if !isSmall {
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        let rim = cardPath.copy(strokingWithWidth: s * 0.007, lineCap: .round, lineJoin: .round, miterLimit: 2)
        ctx.addPath(rim)
        ctx.clip()
        let rimGradient = CGGradient(colorsSpace: colorSpace,
                                     colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.90),
                                              CGColor(red: 1, green: 1, blue: 1, alpha: 0.04),
                                              CGColor(red: 0.06, green: 0.09, blue: 0.15, alpha: 0.16)] as CFArray,
                                     locations: [0.0, 0.5, 1.0])!
        ctx.drawLinearGradient(rimGradient,
                               start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
                               end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fatalError("Cannot allocate bitmap") }
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: url)
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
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
print("Generated \(outputURL.path) [\(variant)]")

if let pngOutputURL {
    let pngImg = renderIcon(pixels: pngPixels)
    try savePNG(pngImg, pixels: pngPixels, to: pngOutputURL)
    print("Generated \(pngOutputURL.path) (\(pngPixels)x\(pngPixels))")
}
