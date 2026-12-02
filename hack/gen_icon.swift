#!/usr/bin/env swift
// Generates Brim's macOS AppIcon.icns (and optional PNG) directly with CoreGraphics.
// Usage: swift hack/gen_icon.swift <output-icns-path> [<output-png-path> [png-pixels]]

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 && CommandLine.arguments.count <= 4 else {
    fputs("usage: swift hack/gen_icon.swift <output.icns> [<output.png> [png-pixels]]\n", stderr)
    exit(2)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let pngOutputURL: URL? = CommandLine.arguments.count >= 3
    ? URL(fileURLWithPath: CommandLine.arguments[2])
    : nil
let pngPixels: Int = CommandLine.arguments.count == 4
    ? (Int(CommandLine.arguments[3]) ?? 512)
    : 512

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("brim-icon-\(UUID().uuidString).iconset", isDirectory: true)

try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

/// Builds a smooth Apple-style G2 continuous squircle path inside `rect`.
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
func drawFresnelRim(
    in ctx: CGContext,
    shapePath: CGPath,
    rect: CGRect,
    lineWidth: CGFloat,
    topLeftColor: CGColor,
    midColor: CGColor,
    bottomRightColor: CGColor,
    colorSpace: CGColorSpace
) {
    ctx.saveGState()
    ctx.addPath(shapePath)
    ctx.clip()

    let stroked = shapePath.copy(
        strokingWithWidth: lineWidth * 2.0,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 2
    )
    ctx.addPath(stroked)
    ctx.clip()

    let rimGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [topLeftColor, midColor, bottomRightColor] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawLinearGradient(
        rimGradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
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

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Apple macOS HIG icon grid: 824x824 continuous squircle centered in 1024x1024
    let inset = s * (100.0 / 1024.0)
    let cardRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let cardRadius = cardRect.width * 0.2237
    let cardPath = squirclePath(in: cardRect, cornerRadius: cardRadius)
    let center = CGPoint(x: cardRect.midX, y: cardRect.midY)

    // =========================================================================
    // LAYER 0 — Deep Obsidian-Emerald Optical Base Squircle
    // =========================================================================

    // Soft grounded ambient drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.016),
        blur: s * 0.036,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.44)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.03, green: 0.07, blue: 0.08, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle cool emerald caustic underglow cast beneath base squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.020),
        blur: s * 0.044,
        color: CGColor(red: 0.08, green: 0.78, blue: 0.58, alpha: 0.22)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(red: 0.03, green: 0.07, blue: 0.08, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clipped optical base body
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Deep luminous obsidian-to-midnight-teal base gradient
    let baseGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.085, green: 0.165, blue: 0.175, alpha: 1.0),
            CGColor(red: 0.042, green: 0.095, blue: 0.110, alpha: 1.0),
            CGColor(red: 0.022, green: 0.052, blue: 0.065, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        baseGradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )

    // Subtle radial interior optical luminance (thick smoked emerald-teal glass depth)
    let interiorLuminance = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.10, green: 0.52, blue: 0.44, alpha: 0.36),
            CGColor(red: 0.06, green: 0.32, blue: 0.30, alpha: 0.16),
            CGColor(red: 0.02, green: 0.06, blue: 0.07, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    ctx.drawRadialGradient(
        interiorLuminance,
        startCenter: CGPoint(x: center.x - cardRect.width * 0.04, y: center.y + cardRect.height * 0.10),
        startRadius: 0,
        endCenter: center,
        endRadius: cardRect.width * 0.66,
        options: [.drawsAfterEndLocation]
    )

    // Secondary cool cyan internal refraction bounce near lower-right
    let cornerCaustic = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.12, green: 0.72, blue: 0.74, alpha: 0.18),
            CGColor(red: 0.08, green: 0.45, blue: 0.50, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        cornerCaustic,
        startCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.18, y: cardRect.minY + cardRect.height * 0.18),
        startRadius: 0,
        endCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.18, y: cardRect.minY + cardRect.height * 0.18),
        endRadius: cardRect.width * 0.46,
        options: []
    )

    // Outer optical slab Fresnel rim
    drawFresnelRim(
        in: ctx,
        shapePath: cardPath,
        rect: cardRect,
        lineWidth: max(0.8, s * (isSmall ? 0.012 : 0.0055)),
        topLeftColor: CGColor(red: 0.85, green: 1.0, blue: 0.96, alpha: 0.34),
        midColor: CGColor(red: 0.45, green: 0.82, blue: 0.78, alpha: 0.09),
        bottomRightColor: CGColor(red: 0.24, green: 0.86, blue: 0.76, alpha: 0.22),
        colorSpace: colorSpace
    )

    // =========================================================================
    // LAYER 1 — Concentric Stacked Frosted Glass Plate
    // =========================================================================
    let plateInset = s * (64.0 / 1024.0)
    let plateRect = cardRect.insetBy(dx: plateInset, dy: plateInset)
    let plateRadius = max(3.0, cardRadius - plateInset)
    let platePath = squirclePath(in: plateRect, cornerRadius: plateRadius)

    // Soft elevated plate shadow cast onto Layer 0
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.010),
        blur: s * 0.024,
        color: CGColor(red: 0.0, green: 0.02, blue: 0.03, alpha: 0.50)
    )
    ctx.addPath(platePath)
    ctx.setFillColor(CGColor(red: 0.06, green: 0.13, blue: 0.14, alpha: 0.85))
    ctx.fillPath()
    ctx.restoreGState()

    // Translucent frosted glass plate interior
    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()

    let plateBodyGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.14, green: 0.25, blue: 0.26, alpha: 0.74),
            CGColor(red: 0.075, green: 0.145, blue: 0.160, alpha: 0.68),
            CGColor(red: 0.055, green: 0.115, blue: 0.135, alpha: 0.76),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        plateBodyGradient,
        start: CGPoint(x: plateRect.minX, y: plateRect.maxY),
        end: CGPoint(x: plateRect.maxX, y: plateRect.minY),
        options: []
    )

    // Directional top-left-to-bottom-right diagonal light sweep (curved glass refraction)
    let lightSweep = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.20),
            CGColor(red: 0.82, green: 0.98, blue: 0.95, alpha: 0.07),
            CGColor(red: 0.50, green: 0.90, blue: 0.86, alpha: 0.015),
            CGColor(red: 0.24, green: 0.88, blue: 0.80, alpha: 0.09),
        ] as CFArray,
        locations: [0.0, 0.28, 0.62, 1.0]
    )!
    ctx.drawLinearGradient(
        lightSweep,
        start: CGPoint(x: plateRect.minX, y: plateRect.maxY),
        end: CGPoint(x: plateRect.maxX, y: plateRect.minY),
        options: []
    )

    // Subtle specular sheen highlight focused at top-left quadrant of the plate
    let topSheen = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        topSheen,
        startCenter: CGPoint(x: plateRect.minX + plateRect.width * 0.20, y: plateRect.maxY - plateRect.height * 0.15),
        startRadius: 0,
        endCenter: CGPoint(x: plateRect.minX + plateRect.width * 0.20, y: plateRect.maxY - plateRect.height * 0.15),
        endRadius: plateRect.width * 0.55,
        options: []
    )

    // Two-pass Fresnel edge specular rim on Layer 1:
    // Pass 1: Crisp bright white specular edge along top/left fading smoothly
    drawFresnelRim(
        in: ctx,
        shapePath: platePath,
        rect: plateRect,
        lineWidth: max(0.8, s * (isSmall ? 0.015 : 0.0065)),
        topLeftColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.64),
        midColor: CGColor(red: 0.85, green: 0.97, blue: 0.96, alpha: 0.12),
        bottomRightColor: CGColor(red: 0.36, green: 0.92, blue: 0.84, alpha: 0.04),
        colorSpace: colorSpace
    )
    // Pass 2: Cool refractive aqua/silver rim along bottom/right edges
    drawFresnelRim(
        in: ctx,
        shapePath: platePath,
        rect: plateRect,
        lineWidth: max(0.6, s * (isSmall ? 0.011 : 0.0045)),
        topLeftColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.06),
        midColor: CGColor(red: 0.64, green: 0.94, blue: 0.92, alpha: 0.18),
        bottomRightColor: CGColor(red: 0.45, green: 0.95, blue: 0.88, alpha: 0.42),
        colorSpace: colorSpace
    )

    // =========================================================================
    // LAYER 2 — Suspended Liquid Glass "Brim" 80% Energy Gauge
    // =========================================================================
    let gaugeRadius = cardRect.width * 0.296
    let strokeWidth = cardRect.width * (isSmall ? 0.105 : 0.084)

    // Recessed translucent glass channel ring with subtle inner depth shadow
    ctx.saveGState()
    ctx.addArc(center: center, radius: gaugeRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.setStrokeColor(CGColor(red: 0.01, green: 0.03, blue: 0.04, alpha: 0.46))
    ctx.setLineWidth(strokeWidth)
    ctx.strokePath()
    ctx.restoreGState()

    // Channel inner-wall specular bevel (subtle light catch on outer lower edge & dark top inner lip)
    if !isSmall {
        let bevelLine = max(1.0, s * 0.003)
        ctx.saveGState()
        ctx.addArc(center: center, radius: gaugeRadius + strokeWidth * 0.48, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.setStrokeColor(CGColor(red: 0.72, green: 0.96, blue: 0.94, alpha: 0.13))
        ctx.setLineWidth(bevelLine)
        ctx.strokePath()

        ctx.addArc(center: center, radius: gaugeRadius - strokeWidth * 0.48, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.setStrokeColor(CGColor(red: 0.0, green: 0.02, blue: 0.03, alpha: 0.35))
        ctx.setLineWidth(bevelLine)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 80% arc (starting at 12 o'clock, sweeping clockwise 288° in Y-up CoreGraphics coordinates)
    let startAngle = CGFloat.pi / 2.0
    let endAngle = startAngle - (.pi * 2.0 * 0.80)
    let arcPath = CGMutablePath()
    arcPath.addArc(center: center, radius: gaugeRadius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
    let strokedArc = arcPath.copy(strokingWithWidth: strokeWidth, lineCap: .round, lineJoin: .round, miterLimit: 2)

    // Soft ambient emerald-cyan glow cast onto Layer 1 by the suspended energy arc
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.004),
        blur: s * 0.028,
        color: CGColor(red: 0.14, green: 0.90, blue: 0.68, alpha: 0.48)
    )
    ctx.addPath(strokedArc)
    ctx.setFillColor(CGColor(red: 0.12, green: 0.84, blue: 0.66, alpha: 0.65))
    ctx.fillPath()
    ctx.restoreGState()

    // Liquid emerald-to-cyan refractive arc fill
    ctx.saveGState()
    ctx.addPath(strokedArc)
    ctx.clip()

    let arcGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.16, green: 0.94, blue: 0.60, alpha: 1.0),
            CGColor(red: 0.10, green: 0.86, blue: 0.74, alpha: 1.0),
            CGColor(red: 0.18, green: 0.80, blue: 0.96, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        arcGradient,
        start: CGPoint(x: center.x, y: center.y + gaugeRadius + strokeWidth / 2),
        end: CGPoint(x: center.x - gaugeRadius * 0.4, y: center.y - gaugeRadius - strokeWidth / 2),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Glossy top glass highlight pass along the arc's upper spine
    let highlightStroke = arcPath.copy(
        strokingWithWidth: strokeWidth * 0.44,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 2
    )
    ctx.saveGState()
    ctx.translateBy(x: 0, y: strokeWidth * 0.16)
    ctx.addPath(highlightStroke)
    ctx.clip()
    let spineHighlight = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.56),
            CGColor(red: 0.85, green: 1.0, blue: 0.96, alpha: 0.18),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    )!
    ctx.drawLinearGradient(
        spineHighlight,
        start: CGPoint(x: center.x, y: center.y + gaugeRadius + strokeWidth),
        end: CGPoint(x: center.x, y: center.y - gaugeRadius - strokeWidth),
        options: []
    )
    ctx.restoreGState()

    // Specular rim around the liquid arc edge
    ctx.addPath(strokedArc)
    ctx.setStrokeColor(CGColor(red: 0.88, green: 1.0, blue: 0.96, alpha: 0.36))
    ctx.setLineWidth(max(0.7, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    // Crystalline floating glass droplet/cap marker at the 80% "brim" limit mark
    let tickX = center.x + cos(endAngle) * gaugeRadius
    let tickY = center.y + sin(endAngle) * gaugeRadius
    let dropletRadius = strokeWidth * 0.30
    let dropletRect = CGRect(
        x: tickX - dropletRadius,
        y: tickY - dropletRadius,
        width: dropletRadius * 2,
        height: dropletRadius * 2
    )

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.004),
        blur: s * 0.012,
        color: CGColor(red: 0.0, green: 0.08, blue: 0.08, alpha: 0.52)
    )
    ctx.setFillColor(CGColor(red: 0.88, green: 0.99, blue: 0.97, alpha: 0.95))
    ctx.fillEllipse(in: dropletRect)
    ctx.restoreGState()

    // Droplet internal glass refraction gradient & bright specular glint
    ctx.saveGState()
    ctx.addEllipse(in: dropletRect)
    ctx.clip()
    let dropletGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            CGColor(red: 0.78, green: 0.98, blue: 0.95, alpha: 0.95),
            CGColor(red: 0.42, green: 0.92, blue: 0.86, alpha: 0.92),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawRadialGradient(
        dropletGrad,
        startCenter: CGPoint(x: tickX - dropletRadius * 0.30, y: tickY + dropletRadius * 0.30),
        startRadius: 0,
        endCenter: CGPoint(x: tickX, y: tickY),
        endRadius: dropletRadius,
        options: []
    )
    ctx.restoreGState()

    // =========================================================================
    // LAYER 3 — Elevated Glass Center Medallion + Crisp Lightning Bolt
    // =========================================================================
    let medallionRadius = gaugeRadius - strokeWidth * 0.74
    let medallionRect = CGRect(
        x: center.x - medallionRadius,
        y: center.y - medallionRadius,
        width: medallionRadius * 2,
        height: medallionRadius * 2
    )
    let medallionPath = CGPath(ellipseIn: medallionRect, transform: nil)

    // Delicate soft depth shadow onto Layer 1 beneath
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.011),
        blur: s * 0.024,
        color: CGColor(red: 0.0, green: 0.02, blue: 0.03, alpha: 0.48)
    )
    ctx.addPath(medallionPath)
    ctx.setFillColor(CGColor(red: 0.10, green: 0.19, blue: 0.21, alpha: 0.92))
    ctx.fillPath()
    ctx.restoreGState()

    // Translucent circular glass lens fill
    ctx.saveGState()
    ctx.addPath(medallionPath)
    ctx.clip()

    let lensFill = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.22, green: 0.36, blue: 0.38, alpha: 0.82),
            CGColor(red: 0.11, green: 0.21, blue: 0.23, alpha: 0.86),
            CGColor(red: 0.07, green: 0.14, blue: 0.16, alpha: 0.92),
        ] as CFArray,
        locations: [0.0, 0.65, 1.0]
    )!
    ctx.drawRadialGradient(
        lensFill,
        startCenter: CGPoint(x: center.x - medallionRadius * 0.28, y: center.y + medallionRadius * 0.32),
        startRadius: 0,
        endCenter: center,
        endRadius: medallionRadius,
        options: [.drawsAfterEndLocation]
    )

    // Upper curved glass sheen across lens
    let lensSheen = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.24),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        lensSheen,
        start: CGPoint(x: medallionRect.minX, y: medallionRect.maxY),
        end: CGPoint(x: medallionRect.midX + medallionRadius * 0.25, y: medallionRect.midY - medallionRadius * 0.15),
        options: []
    )

    // Medallion Fresnel circular rim
    drawFresnelRim(
        in: ctx,
        shapePath: medallionPath,
        rect: medallionRect,
        lineWidth: max(0.7, s * (isSmall ? 0.014 : 0.0055)),
        topLeftColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.56),
        midColor: CGColor(red: 0.78, green: 0.96, blue: 0.94, alpha: 0.14),
        bottomRightColor: CGColor(red: 0.32, green: 0.90, blue: 0.84, alpha: 0.38),
        colorSpace: colorSpace
    )
    ctx.restoreGState()

    // Precision crisp white-to-ice-silver lightning bolt symbol
    let boltScale = medallionRadius * (isSmall ? 0.80 : 0.74)
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: center.x + boltScale * 0.14, y: center.y + boltScale * 0.88))
    bolt.addLine(to: CGPoint(x: center.x - boltScale * 0.56, y: center.y - boltScale * 0.06))
    bolt.addLine(to: CGPoint(x: center.x - boltScale * 0.04, y: center.y - boltScale * 0.06))
    bolt.addLine(to: CGPoint(x: center.x - boltScale * 0.16, y: center.y - boltScale * 0.88))
    bolt.addLine(to: CGPoint(x: center.x + boltScale * 0.56, y: center.y + boltScale * 0.08))
    bolt.addLine(to: CGPoint(x: center.x + boltScale * 0.04, y: center.y + boltScale * 0.08))
    bolt.closeSubpath()

    // Bolt drop shadow onto glass lens
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.005),
        blur: s * 0.014,
        color: CGColor(red: 0.0, green: 0.04, blue: 0.05, alpha: 0.45)
    )
    ctx.addPath(bolt)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.99, blue: 1.0, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Bolt crisp white-to-ice-silver vertical gradient fill
    ctx.saveGState()
    ctx.addPath(bolt)
    ctx.clip()
    let boltGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            CGColor(red: 0.91, green: 0.97, blue: 0.99, alpha: 1.0),
            CGColor(red: 0.76, green: 0.93, blue: 0.95, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        boltGradient,
        start: CGPoint(x: center.x, y: center.y + boltScale * 0.88),
        end: CGPoint(x: center.x, y: center.y - boltScale * 0.88),
        options: []
    )
    ctx.restoreGState()

    // Crisp specular edge around bolt
    ctx.saveGState()
    ctx.addPath(bolt)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.65))
    ctx.setLineWidth(max(0.5, s * 0.003))
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Restore Layer 1 clip and Layer 0 clip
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
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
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

if let pngOutputURL {
    let pngImg = renderIcon(pixels: pngPixels)
    try savePNG(pngImg, pixels: pngPixels, to: pngOutputURL)
    print("Generated \(pngOutputURL.path) (\(pngPixels)x\(pngPixels))")
}
