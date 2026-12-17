import AppKit
import BrimCore
import SwiftUI

// MARK: - Input state

/// Everything the menu bar needs to draw itself, in one value type.
///
/// The renderer is deliberately free of `BrimStore` so the same value can be driven by a live
/// snapshot, by the Settings previews, or by a test without a daemon running.
struct MenuBarRenderState: Equatable, Sendable {
    var style: MenuBarIconStyle
    var connection: DaemonConnectionState
    /// Battery charge in `0...100`, or `nil` while the daemon has not reported it yet.
    var chargePercent: Int?
    var statusMode: BrimStatusMode
    var native: Bool
    /// Adapter input power as reported by the daemon, in watts.
    var acPowerWatts: Double?
    /// Positive while the battery is charging, negative while it is discharging.
    var batteryPowerWatts: Double?
    /// Whole-machine draw in watts.
    var systemPowerWatts: Double?
    /// `true` when the charger is connected and enabled but delivering no power.
    var supplyWarning: Bool

    init(
        style: MenuBarIconStyle = .batteryAndPercent,
        connection: DaemonConnectionState = .connected,
        chargePercent: Int? = nil,
        statusMode: BrimStatusMode = .unknown,
        native: Bool = false,
        acPowerWatts: Double? = nil,
        batteryPowerWatts: Double? = nil,
        systemPowerWatts: Double? = nil,
        supplyWarning: Bool = false
    ) {
        self.style = style
        self.connection = connection
        self.chargePercent = chargePercent.map { min(max($0, 0), 100) }
        self.statusMode = statusMode
        self.native = native
        self.acPowerWatts = acPowerWatts
        self.batteryPowerWatts = batteryPowerWatts
        self.systemPowerWatts = systemPowerWatts
        self.supplyWarning = supplyWarning
    }

    /// A plausible connected snapshot for previews and the Settings style picker.
    static let sample = MenuBarRenderState(
        style: .batteryAndPercent,
        connection: .connected,
        chargePercent: 78,
        statusMode: .holding,
        acPowerWatts: 31.4,
        batteryPowerWatts: 0,
        systemPowerWatts: 14.2
    )
}

// MARK: - Rendered output

/// The finished menu bar presentation: an image, optional text, and the strings that make it
/// legible to VoiceOver and to the pointer tooltip.
struct MenuBarRenderedContent {
    /// Always a template image, so macOS inverts it cleanly on light and dark menu bars alike.
    var image: NSImage?
    /// Text shown next to (or instead of) the image.
    var title: String
    /// How to draw `title`. Percentages and wattages use monospaced digits so the item does not
    /// jitter horizontally on every update; status words use proportional digits instead.
    var titleStyle: TitleStyle = .numeric
    var accessibilityValue: String
    var tooltip: String

    var showsText: Bool { !title.isEmpty }

    /// Font description for the title. Kept as plain values so the content stays `Sendable` and
    /// so the caller can resolve it against whatever appearance is current.
    struct TitleStyle: Equatable, Sendable {
        var size: CGFloat
        var weight: Weight
        var monospacedDigits: Bool

        enum Weight: Equatable, Sendable {
            case regular, medium
        }

        /// Status item metrics: 11.5 pt medium, crisp over transparent macOS 26 menu bars.
        static let numeric = TitleStyle(size: 11.5, weight: .medium, monospacedDigits: true)
        /// Status words, which read better with proportional figures.
        static let label = TitleStyle(size: 11.5, weight: .regular, monospacedDigits: false)

        var font: NSFont {
            let resolved: NSFont.Weight = weight == .medium ? .medium : .regular
            return monospacedDigits
                ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: resolved)
                : NSFont.systemFont(ofSize: size, weight: resolved)
        }
    }
}

// MARK: - Renderer

@MainActor
enum MenuBarIconRenderer {

    /// Ring geometry, exposed so the Settings previews and the status item agree exactly.
    static let ringSize = GlyphDrawing.ringSize
    static let ringLineWidth: CGFloat = 1.8

    // MARK: Entry point

    static func render(_ state: MenuBarRenderState, l10n: BrimL10n) -> MenuBarRenderedContent {
        guard state.connection == .connected else {
            return connectionContent(state.connection,
                                     showsText: state.style != .batteryOnly, l10n: l10n)
        }

        let battery = BatteryReadout(charge: state.chargePercent)
        let status = StatusReadout(state: state, l10n: l10n)
        let plan = DrawingPlan(state: state, battery: battery, status: status)

        var content = MenuBarRenderedContent(
            image: image(for: plan),
            title: title(for: state, battery: battery),
            titleStyle: .numeric,
            accessibilityValue: accessibilityValue(state.style, battery: battery, status: status,
                                                   state: state, l10n: l10n),
            tooltip: tooltip(battery: battery, location: status.label, state: state, l10n: l10n)
        )
        if content.image == nil, content.title.isEmpty { content.title = "—" }
        return content
    }

    // MARK: Text

    private static func title(for state: MenuBarRenderState, battery: BatteryReadout) -> String {
        switch state.style {
        case .batteryOnly, .ring:
            ""
        case .batteryAndPercent, .percentOnly, .ringWithPercent:
            battery.percent.map { "\($0)%" } ?? "—"
        case .livePower:
            powerText(state)
        case .percentAndPower:
            if let percent = battery.percent {
                "\(percent)% · \(powerText(state))"
            } else {
                powerText(state)
            }
        }
    }

    /// Live wattage, written the way macOS writes power: `"14.2W"`, `"+28W"`, `"-9.4W"`.
    ///
    /// The signed battery figure is the honest headline while the pack is actually moving
    /// charge, so `+28W` means "charging at 28 W" and `-9.4W` means "drawing 9.4 W from the
    /// battery". Once the pack is idle (holding, sailing, topped up) the battery reads ~0 W and
    /// the interesting number becomes what the machine itself is consuming.
    private static func powerText(_ state: MenuBarRenderState) -> String {
        if let battery = state.batteryPowerWatts, abs(battery) >= 0.5 {
            return watts(battery, explicitSign: true)
        }
        if let system = state.systemPowerWatts { return watts(system) }
        if let adapter = state.acPowerWatts { return watts(adapter) }
        if state.chargePercent != nil || state.batteryPowerWatts != nil { return "0W" }
        return "—"
    }

    /// One decimal place, dropped when it is a trailing zero: `"9.4W"`, `"14.2W"`, `"+28W"`.
    /// Power readings jitter by a few hundred milliwatts, so a fixed `%.0f` would hide real
    /// movement below 10 W and a fixed `%.1f` would print `"14.0W"` for a clean 14 W.
    private static func watts(_ value: Double, explicitSign: Bool = false) -> String {
        guard value.isFinite else { return "—" }
        let magnitude = abs(value)
        guard magnitude >= 0.05 else { return "0W" }
        var number = String(format: "%.1f", magnitude)
        if number.hasSuffix(".0") { number.removeLast(2) }
        // Above 99 W the decimal is noise, and menu bar space is at a premium.
        if magnitude >= 99 { number = String(format: "%.0f", magnitude.rounded()) }
        let sign = value < -0.25 ? "-" : (explicitSign && value > 0.25 ? "+" : "")
        return sign + number + "W"
    }

    // MARK: Accessibility & tooltip

    private static func accessibilityValue(
        _ style: MenuBarIconStyle,
        battery: BatteryReadout,
        status: StatusReadout,
        state: MenuBarRenderState,
        l10n: BrimL10n
    ) -> String {
        var parts: [String] = [battery.spoken(l10n: l10n), status.label]
        if style == .livePower || style == .percentAndPower,
           let power = spokenPower(state, l10n: l10n) { parts.append(power) }
        if state.supplyWarning, style != .livePower, style != .percentAndPower {
            parts.append(l10n.t("Charger delivering no power", "充电器未输出功率"))
        }
        return parts.joined(separator: ", ")
    }

    private static func spokenPower(_ state: MenuBarRenderState, l10n: BrimL10n) -> String? {
        if let battery = state.batteryPowerWatts, abs(battery) >= 0.5 {
            return l10n.dashboard.batteryPower + " "
                + l10n.t(battery < 0 ? "−" : "+", battery < 0 ? "−" : "+") + watts(abs(battery))
        }
        return state.systemPowerWatts.map { l10n.dashboard.systemPower + " " + watts($0) }
    }

    private static func tooltip(
        battery: BatteryReadout, location: String, state: MenuBarRenderState, l10n: BrimL10n
    ) -> String {
        var parts: [String] = [l10n.app.name, battery.spoken(l10n: l10n), location]
        if (state.style == .livePower || state.style == .percentAndPower || state.supplyWarning),
           let power = spokenPower(state, l10n: l10n) {
            parts.append(power)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Connection problems

    private static func connectionContent(
        _ connection: DaemonConnectionState, showsText: Bool, l10n: BrimL10n
    ) -> MenuBarRenderedContent {
        let label: String
        let symbol: String
        let detail: String
        switch connection {
        case .connecting:
            label = l10n.status.connecting
            symbol = "circle.dotted"
            detail = l10n.t("Waiting for the Brim daemon to respond.", "正在等待 Brim 守护进程响应。")
        case .daemonNotRunning:
            label = l10n.status.daemonUnavailable
            symbol = "exclamationmark.circle"
            detail = l10n.errors.daemonNotRunning
        case .permissionDenied:
            label = l10n.status.permissionDenied
            symbol = "exclamationmark.circle"
            detail = l10n.errors.permissionDenied
        case .error:
            label = l10n.status.connectionError
            symbol = "exclamationmark.circle"
            detail = l10n.errors.transportFailed
        case .connected:
            label = l10n.status.connected
            symbol = "circle.dotted"
            detail = ""
        }

        return MenuBarRenderedContent(
            image: GlyphDrawing.statusImage(symbol, height: showsText ? 10.5 : 11.5,
                                            trailingGap: showsText ? 2 : 0),
            title: showsText ? label : "",
            titleStyle: .label,
            accessibilityValue: detail.isEmpty ? label : "\(label), \(detail)",
            tooltip: detail.isEmpty
                ? "\(l10n.app.name) · \(label)"
                : "\(l10n.app.name) · \(label) · \(detail)"
        )
    }

    // MARK: Images

    private static func image(for plan: DrawingPlan) -> NSImage? {
        switch plan.style {
        case .batteryOnly:
            return GlyphDrawing.batteryImage(plan)
        case .batteryAndPercent:
            return GlyphDrawing.batteryImage(plan, trailingGap: 2)
        case .percentOnly, .livePower, .percentAndPower:
            guard let symbol = plan.badgeSymbol else { return nil }
            return GlyphDrawing.statusImage(symbol, height: 10.5, trailingGap: 2.5)
        case .ring, .ringWithPercent:
            return GlyphDrawing.ringImage(plan, size: ringSize, lineWidth: ringLineWidth)
        }
    }
}

// MARK: - Drawing surface

/// A tiny AppKit drawing surface that keeps every stroked edge and filled rectangle on a
/// physical pixel boundary, so a drawn glyph is as sharp as an SF Symbol rather than a
/// resampled bitmap.
///
/// Drawing is intentionally nonisolated: `NSImage` may invoke its drawing handler on any thread
/// while resolving the image (window capture, template caching), and a menu bar glyph must not
/// depend on the main actor being available at that moment.
enum MenuBarCanvas {
    struct Surface {
        let context: CGContext
        /// Backing-store pixels per point for the destination surface.
        let scale: CGFloat

        /// Snaps a coordinate onto a pixel boundary.
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

        /// Snaps a stroke width so it covers a whole number of device pixels.
        func lineWidth(_ points: CGFloat) -> CGFloat {
            max(1, (points * scale).rounded()) / scale
        }

        func stroke(_ path: NSBezierPath, alpha: CGFloat) {
            guard alpha > 0 else { return }
            context.saveGState()
            context.setAlpha(alpha)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            NSColor.black.setStroke()
            path.stroke()
            context.restoreGState()
        }

        func fill(_ path: NSBezierPath, alpha: CGFloat) {
            guard alpha > 0 else { return }
            context.saveGState()
            context.setAlpha(alpha)
            NSColor.black.setFill()
            path.fill()
            context.restoreGState()
        }

        /// Draws `symbol` scaled to fit `size` with its ink centred in `box`.
        ///
        /// Two details keep this looking native. Ink, not the symbol's em box, is what gets
        /// centred — `bolt.fill`'s em box is far taller than the bolt, and centring the em box
        /// would push the glyph visibly off centre. And the glyph is fitted by measure rather
        /// than by point size, so a wide `powerplug.fill` and a narrow `exclamationmark` end up
        /// with the same optical height.
        func drawSymbol(_ symbol: String, fitted: CGSize, centeredIn box: NSRect,
                        weight: NSFont.Weight = .bold) {
            guard let fitted = SymbolInk.fit(symbol, in: fitted, weight: weight) else { return }
            context.saveGState()
            // Filled badge glyphs must be fully opaque, otherwise they read as grey.
            context.setAlpha(1)
            context.setBlendMode(.normal)
            fitted.image.draw(
                at: NSPoint(
                    x: snap(box.midX - fitted.ink.midX),
                    y: snap(box.midY - fitted.ink.midY)
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
            context.restoreGState()
        }
    }

    /// Runs `body` on the current graphics context, reading the scale of the surface being drawn
    /// into rather than the screen's, so off-screen, 2x, and 3x Retina surfaces are pixel-exact.
    static func draw(in rect: NSRect, _ body: (Surface) -> Void) {
        guard let graphics = NSGraphicsContext.current else { return }
        let context = graphics.cgContext
        let t = context.userSpaceToDeviceSpaceTransform
        let scale = hypot(t.a, t.b)
        graphics.shouldAntialias = true
        body(Surface(context: context, scale: scale > 0 ? scale : 2))
    }
}

// MARK: - Symbol measurement

/// An SF Symbol scaled so its ink fits a target box, with the ink's centre recorded so callers
/// can centre the visible glyph instead of its em box.
struct SymbolInk {
    let image: NSImage
    /// Ink rectangle in the image's own drawing space.
    let ink: CGRect

    /// A symbol whose ink is scaled to fit `target`, centred on the ink rather than the em box.
    static func fit(_ symbol: String, in target: CGSize, weight: NSFont.Weight) -> SymbolInk? {
        // Measure once at a large probe size to learn the symbol's ink aspect, then pick the
        // point size that makes that ink match the target. Measuring at the final size keeps the
        // glyph optically consistent instead of trusting an exact linear scale.
        guard let probe = measurement(symbol, weight: weight, pointSize: probePointSize),
              probe.ink.width > 0, probe.ink.height > 0 else { return nil }
        let factor = min(target.width / probe.ink.width, target.height / probe.ink.height)
        guard factor.isFinite, factor > 0 else { return nil }

        let pointSize = (probePointSize * factor * 4).rounded() / 4
        guard let final = measurement(symbol, weight: weight, pointSize: pointSize) else {
            return SymbolInk(image: probe.image, ink: probe.ink)
        }
        return SymbolInk(image: final.image, ink: final.ink)
    }

    /// Probe size: large enough that the measured ink aspect is accurate, small enough that the
    /// one-off measurement stays cheap.
    private static let probePointSize: CGFloat = 24

    private static func measurement(
        _ symbol: String, weight: NSFont.Weight, pointSize: CGFloat
    ) -> SymbolInk? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight)) else { return nil }
        if let cached = InkCache.shared.ink(for: symbol, weight: weight, pointSize: pointSize) {
            return SymbolInk(image: image, ink: cached)
        }
        guard let measured = image.inkBox else { return nil }
        InkCache.shared.store(measured, for: symbol, weight: weight, pointSize: pointSize)
        return SymbolInk(image: image, ink: measured)
    }

    /// Process-wide memo for symbol ink measurements, which never change for a given symbol.
    fileprivate final class InkCache: @unchecked Sendable {
        static let shared = InkCache()
        private let lock = NSLock()
        private var entries: [String: CGRect] = [:]

        func ink(for symbol: String, weight: NSFont.Weight, pointSize: CGFloat) -> CGRect? {
            lock.lock()
            defer { lock.unlock() }
            return entries["\(symbol)@\(weight.rawValue)@\(pointSize)"]
        }

        func store(_ rect: CGRect, for symbol: String, weight: NSFont.Weight, pointSize: CGFloat) {
            lock.lock()
            defer { lock.unlock() }
            entries["\(symbol)@\(weight.rawValue)@\(pointSize)"] = rect
        }
    }
}

extension NSImage {
    /// Tight bounding box of this image's non-transparent pixels, in its own drawing space.
    fileprivate var inkBox: CGRect? {
        let width = Int(ceil(size.width)), height = Int(ceil(size.height))
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
              ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.set()
        draw(in: NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
             from: .zero, operation: .sourceOver, fraction: 1)

        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        // Bitmap rows start at the top; the drawing space starts at the bottom. Flip back.
        let scaleX = size.width / CGFloat(width)
        let scaleY = size.height / CGFloat(height)
        return CGRect(
            x: CGFloat(minX) * scaleX,
            y: CGFloat(height - 1 - maxY) * scaleY,
            width: CGFloat(maxX - minX + 1) * scaleX,
            height: CGFloat(maxY - minY + 1) * scaleY
        )
    }
}

// MARK: - Glyph drawing

/// All menu bar glyph construction. Free of actor isolation so AppKit may resolve the images
/// whenever and wherever it likes.
enum GlyphDrawing {
    /// Height of every drawn glyph. Status items are 22 pt tall; 14 pt sits comfortably inside
    /// and keeps drawn strokes on whole device pixels at 1x and 2x.
    static let iconHeight: CGFloat = 14
    /// The ring is drawn at a true 16 × 16 so its 1.8 pt stroke lands on whole device pixels;
    /// the taller box still sits well inside a 22 pt status item.
    static let ringSize: CGFloat = 16

    /// macOS-style battery proportions refined for transparent macOS 26 menu bars:
    /// an 18 × 10 pt body with a crisp 1.3 pt (device-pixel-snapped) outline, a 2.2 pt corner,
    /// and a 1.5 × 4.0 pt terminal nub clearly separated from the body.
    static let body = CGSize(width: 18, height: 10)
    static let bodyRadius: CGFloat = 2.2
    static let batteryStrokeWidth: CGFloat = 1.3
    static let nubGap: CGFloat = 0.75
    static let nubWidth: CGFloat = 1.5
    static let nubHeight: CGFloat = 4.0
    static let badgeGap: CGFloat = 1.5
    static let badgeBox = CGSize(width: 6.5, height: 8.0)

    /// Trailing edge of the battery outline, nub included.
    static var batteryWidth: CGFloat { body.width + nubGap + nubWidth }

    // MARK: Symbol images

    /// An SF Symbol as a template image, padded on the trailing edge so the gap to the text is
    /// identical whichever glyph is showing.
    static func statusImage(_ symbol: String, height: CGFloat, trailingGap: CGFloat) -> NSImage? {
        guard let fitted = SymbolInk.fit(symbol, in: CGSize(width: height * 1.6, height: height),
                                         weight: .semibold) else { return nil }
        let width = ceil(fitted.ink.width + trailingGap)
        let image = NSImage(
            size: NSSize(width: width, height: GlyphDrawing.iconHeight), flipped: false
        ) { rect in
            MenuBarCanvas.draw(in: rect) { canvas in
                let x = canvas.snap((width - trailingGap - fitted.ink.width) / 2 - fitted.ink.minX)
                let y = canvas.snap((GlyphDrawing.iconHeight - fitted.ink.height) / 2 - fitted.ink.minY)
                fitted.image.draw(
                    at: NSPoint(x: x, y: y),
                    from: .zero, operation: .sourceOver, fraction: 1
                )
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: Battery

    static func batteryImage(_ plan: DrawingPlan, trailingGap: CGFloat = 0) -> NSImage {
        let badgeWidth = plan.badgeSymbol == nil ? 0 : badgeGap + badgeBox.width
        let image = NSImage(
            size: NSSize(width: ceil(batteryWidth + badgeWidth + trailingGap),
                         height: GlyphDrawing.iconHeight),
            flipped: false
        ) { rect in
            MenuBarCanvas.draw(in: rect) { canvas in drawBattery(canvas, plan: plan) }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Outline, nub and proportional fill.
    ///
    /// The charge-state glyph sits *outside* the body rather than being punched into it, which
    /// is a deliberate departure from `battery.100percent.bolt`.
    ///
    /// A knockout was tried first. At 18 × 10 pt the hole needed to keep a bolt legible is about
    /// 8 × 8, and clearing that from the body removes roughly a third of a partly-filled bar, so
    /// 80% starts to read as 55%. Worse, clearing with a `.clear` blend also eats the outline
    /// where the two overlap, which leaves the body looking broken rather than cut out.
    /// Keeping the badge adjacent keeps the bar an exact level indicator and the glyph whole.
    static func drawBattery(_ canvas: MenuBarCanvas.Surface, plan: DrawingPlan) {
        let line = canvas.lineWidth(batteryStrokeWidth)
        let bodyRect = NSRect(
            x: canvas.snap(0),
            y: canvas.snap((GlyphDrawing.iconHeight - body.height) / 2),
            width: canvas.snap(body.width),
            height: canvas.snap(body.height)
        ).insetBy(dx: line / 2, dy: line / 2)

        let outline = NSBezierPath(roundedRect: bodyRect, xRadius: bodyRadius, yRadius: bodyRadius)
        outline.lineWidth = line
        if plan.isChargeUnknown {
            // A dashed outline reads as "no reading", which an empty solid body would not: that
            // is exactly what a genuinely flat battery looks like.
            let dash = canvas.lineWidth(1.6)
            outline.setLineDash([dash, dash], count: 2, phase: 0)
            outline.lineCapStyle = .butt
        }
        canvas.stroke(outline, alpha: plan.dimming)

        // Terminal nub: a filled half-capsule set cleanly off the body so it stays sharp over
        // transparent wallpapers.
        let nub = NSRect(
            x: canvas.snap(bodyRect.maxX + line / 2 + nubGap),
            y: canvas.snap(bodyRect.midY - nubHeight / 2),
            width: canvas.snap(nubWidth),
            height: canvas.snap(nubHeight)
        )
        canvas.fill(NSBezierPath(roundedRect: nub, xRadius: nubWidth / 2, yRadius: nubWidth / 2),
                    alpha: plan.dimming)

        // Fill up to the *inside* of the stroke, so a full battery reads solid with no white
        // seam and 78% fills 78% of the visible body rather than reading as a much emptier one.
        // `bodyRect` is already inset by half a line for the centre-stroked outline, so the
        // inner edge sits one further half-line in.
        let interior = bodyRect.insetBy(dx: line / 2, dy: line / 2)
        if plan.showsFillPixels, plan.fillFraction > 0 {
            // No minimum beyond a single pixel: an 8% battery must look like 8%, not like the
            // quarter-full stub a rounded minimum would produce.
            let fillWidth = canvas.snap(max(canvas.lineWidth(1), interior.width * plan.fillFraction))
            let fill = NSRect(x: interior.minX, y: interior.minY,
                              width: fillWidth, height: interior.height)
            // The fill's corners follow the stroke's inner curve so no white sliver is left at
            // a full charge, but a narrow bar still gets rounded ends.
            let radius = min(max(0, bodyRadius - line), fillWidth / 2)
            canvas.fill(NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius),
                        alpha: plan.dimming)
        }

        guard let badge = plan.badgeSymbol else { return }
        canvas.drawSymbol(
            badge, fitted: badgeBox,
            centeredIn: NSRect(x: batteryWidth + badgeGap, y: 0,
                               width: badgeBox.width, height: GlyphDrawing.iconHeight)
        )
    }

    // MARK: Ring

    /// The ring is a square image so its arc is a true circle; the 16 pt square still sits well
    /// inside a 22 pt status item.
    static func ringImage(_ plan: DrawingPlan, size: CGFloat, lineWidth: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            MenuBarCanvas.draw(in: rect) { canvas in
                drawRing(canvas, plan: plan, lineWidth: lineWidth, in: rect)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    static func drawRing(
        _ canvas: MenuBarCanvas.Surface, plan: DrawingPlan, lineWidth: CGFloat, in rect: NSRect
    ) {
        let stroke = canvas.lineWidth(lineWidth)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius = (min(rect.width, rect.height) - stroke) / 2

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = stroke
        canvas.stroke(track, alpha: plan.dimming * 0.34)

        if plan.showsFillPixels, plan.fillFraction > 0 {
            let arc = NSBezierPath()
            // 90° is 12 o'clock; sweeping from 90° minus the charged fraction up to 90° runs the
            // fill clockwise from the top, the way every macOS progress ring fills.
            arc.appendArc(withCenter: center, radius: radius,
                          startAngle: 90 - 360 * plan.fillFraction, endAngle: 90)
            arc.lineWidth = stroke
            arc.lineCapStyle = .round
            canvas.stroke(arc, alpha: plan.dimming)
        }

        // The centre glyph is sized to clear the ring's inner edge with a visible margin, so it
        // never touches — let alone knocks a hole in — the arc at any charge level.
        let clearance = (radius - stroke / 2) * 2 * 0.66
        switch plan.centerGlyph {
        case .none:
            break
        case .dot:
            let dotSize = canvas.snap(2.8)
            let dot = NSRect(
                x: canvas.snap(center.x - dotSize / 2),
                y: canvas.snap(center.y - dotSize / 2),
                width: dotSize,
                height: dotSize
            )
            canvas.fill(NSBezierPath(ovalIn: dot), alpha: plan.dimming)
        case .symbol(let name):
            canvas.drawSymbol(name, fitted: CGSize(width: clearance, height: clearance),
                              centeredIn: NSRect(x: center.x - clearance / 2,
                                                 y: center.y - clearance / 2,
                                                 width: clearance, height: clearance))
        }
    }
}

// MARK: - Readouts

/// Charge presentation shared by every style.
enum BatteryReadout: Equatable, Sendable {
    case unknown
    case level(Int)

    init(charge: Int?) {
        if let charge { self = .level(min(max(charge, 0), 100)) } else { self = .unknown }
    }

    var percent: Int? {
        switch self {
        case .unknown: nil
        case .level(let level): level
        }
    }

    /// `0...1`. Unknown charge draws no fill rather than inventing a value.
    var fraction: Double {
        guard let percent else { return 0 }
        return Double(percent) / 100
    }

    func spoken(l10n: BrimL10n) -> String {
        switch self {
        case .unknown: l10n.dashboard.noData
        case .level(let level): l10n.dashboard.batteryPercent(level)
        }
    }
}

/// The daemon's status mode folded into what a 14 pt glyph can actually communicate.
struct StatusReadout: Equatable, Sendable {
    enum Glyph: Equatable, Sendable {
        case charging, holding, discharging, heat, warning, calibrating, sailing, paused, unknown

        var symbol: String? {
            switch self {
            case .charging: "bolt.fill"
            case .holding: "powerplug.fill"
            case .discharging: "arrow.down"
            case .heat: "flame.fill"
            case .warning: "exclamationmark"
            case .calibrating: "arrow.triangle.2.circlepath"
            case .sailing: nil
            case .paused: "slash.circle"
            case .unknown: nil
            }
        }
    }

    let glyph: Glyph
    let label: String

    init(state: MenuBarRenderState, l10n: BrimL10n) {
        // A charger that is plugged in, enabled, and delivering nothing is the single most
        // important thing the icon can say, so it outranks the ordinary mode.
        glyph = if state.supplyWarning, state.statusMode != .heatProtection {
            .warning
        } else {
            switch state.statusMode {
            case .charging, .topUp: .charging
            case .holding: .holding
            case .discharging, .autoDischarging, .onBattery: .discharging
            case .heatProtection: .heat
            case .calibrating: .calibrating
            case .sailing: .sailing
            case .disabled: .paused
            case .unknown: .unknown
            }
        }
        label = l10n.statusTitle(state.statusMode, native: state.native)
    }
}

/// One resolved set of drawing decisions, computed once on the main actor and then handed to the
/// thread-agnostic drawing code as a plain value type.
struct DrawingPlan: Sendable {
    enum CenterGlyph: Equatable, Sendable {
        case none
        case dot
        case symbol(String)
    }

    let style: MenuBarIconStyle
    let fillFraction: Double
    let showsFillPixels: Bool
    let badgeSymbol: String?
    let centerGlyph: CenterGlyph
    let dimming: CGFloat
    /// `true` when the daemon has not reported a charge yet.
    let isChargeUnknown: Bool

    init(state: MenuBarRenderState, battery: BatteryReadout, status: StatusReadout) {
        style = state.style
        fillFraction = battery.fraction
        isChargeUnknown = battery.percent == nil
        // Unknown charge stays legible but obviously inert: an outline with no fill, drawn at
        // reduced but still clearly visible opacity.
        dimming = battery.percent == nil ? 0.7 : 1

        switch state.style {
        case .batteryOnly, .batteryAndPercent:
            // Charging at a stale 0% still deserves a visible bar.
            showsFillPixels = (battery.percent ?? 0) > 0 || status.glyph == .charging
            badgeSymbol = status.glyph.symbol
            centerGlyph = .none

        case .percentOnly, .livePower, .percentAndPower:
            showsFillPixels = false
            // Text-only styles stay uncluttered: only a genuinely different power state earns
            // the space next to the number. Holding and sailing look identical to the user, and
            // a calibration arrow at 10 pt is unreadable, so neither appears.
            badgeSymbol = switch status.glyph {
            case .charging, .discharging, .heat, .warning: status.glyph.symbol
            case .holding, .calibrating, .sailing, .paused, .unknown: nil
            }
            centerGlyph = .none

        case .ring, .ringWithPercent:
            showsFillPixels = battery.percent != nil
            badgeSymbol = status.glyph.symbol
            centerGlyph = switch status.glyph {
            case .charging, .discharging, .heat, .warning:
                status.glyph.symbol.map(CenterGlyph.symbol) ?? .dot
            case .holding:
                .dot
            case .calibrating, .sailing, .paused, .unknown:
                .none
            }
        }
    }
}

// MARK: - SwiftUI preview helper

/// Renders one menu bar style exactly as the status item does, using the same template image and
/// the same digit metrics. Settings → Appearance uses this so every option previews for real.
struct MenuBarStylePreviewView: View {
    let style: MenuBarIconStyle
    private let state: MenuBarRenderState
    private let l10n: BrimL10n

    init(style: MenuBarIconStyle, state: MenuBarRenderState? = nil, l10n: BrimL10n = BrimL10n()) {
        self.style = style
        var resolved = state ?? .sample
        resolved.style = style
        self.state = resolved
        self.l10n = l10n
    }

    var body: some View {
        let content = MenuBarIconRenderer.render(state, l10n: l10n)
        HStack(spacing: 4) {
            if let image = content.image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .frame(width: image.size.width, height: image.size.height)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
            }
            if content.showsText {
                Text(content.title)
                    .font(Font(content.titleStyle.font))
                    .foregroundStyle(.primary)
            }
        }
        .frame(minWidth: 52, minHeight: 20, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.accessibilityValue)
        .help(content.tooltip)
    }
}
