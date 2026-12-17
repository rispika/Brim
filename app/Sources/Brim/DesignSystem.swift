import AppKit
import BrimCore
import SwiftUI

// MARK: - Brim Apple macOS 26+/27 Frosted Liquid Glass Design System
//
// - macOS 26+/27: Native `NSGlassEffectView(style: .regular)`, SwiftUI `.glassEffect(.regular)`,
//   `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent`, and official segmented `Picker`
//   for authentic Apple Liquid Glass frosted Gaussian blur and fluid water-droplet selection.
// - macOS 14–15: Graceful native translucent & system control fallback with crisp specular hairlines.

enum BrimGlass {
    static let panelWidth: CGFloat = 352
    static let panelCornerRadius: CGFloat = 24
    /// Popover cards. Dashboards pass `dashboardCardCornerRadius` instead.
    static let cardCornerRadius: CGFloat = 16
    static let dashboardCardCornerRadius: CGFloat = 18
    static let controlCornerRadius: CGFloat = 10
    static let popoverHorizontalPadding: CGFloat = 11
    static let windowHeaderHeight: CGFloat = 48
    /// Left clearance on full-size-content macOS windows for close/min/zoom traffic lights.
    static let trafficLightInset: CGFloat = 78

    static func specularRim(for scheme: ColorScheme, emphasis: Double = 1.0) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.22 * emphasis),
                    Color.white.opacity(0.08 * emphasis),
                    Color.white.opacity(0.05 * emphasis),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.92 * emphasis),
                Color.black.opacity(0.08 * emphasis),
                Color.black.opacity(0.05 * emphasis),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static func neutralFill(for scheme: ColorScheme, elevated: Bool = false) -> Color {
        if scheme == .dark {
            return Color.white.opacity(elevated ? 0.105 : 0.075)
        }
        return Color.white.opacity(elevated ? 0.80 : 0.68)
    }

    /// Tier 2 capsule/groove fill — a touch darker than the card so nested controls read as inset.
    static func insetFill(for scheme: ColorScheme) -> Color {
        if scheme == .dark {
            return Color.white.opacity(0.07)
        }
        return Color.black.opacity(0.045)
    }
}

// MARK: - Restrained Semantic Palette (no traffic-light fills)

/// One semantic colour per meaning, used only for status dots, arcs, slider lanes and badges.
/// Everyday “on AC power, holding” stays neutral grey so a plugged-in Mac looks calm, not festive.
enum BrimPalette {
    /// Actively charging / healthy cells.
    static func charging(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.19, green: 0.82, blue: 0.35) : Color(red: 0.12, green: 0.66, blue: 0.29)
    }

    /// Sailing lane, calibration, PD handshake, primary tint.
    static func sailing(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.04, green: 0.52, blue: 1.0) : Color(red: 0.0, green: 0.48, blue: 1.0)
    }

    /// Discharge, thermal warning, conflicts.
    static func discharge(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.62, blue: 0.04) : Color(red: 0.85, green: 0.47, blue: 0.02)
    }

    /// Heat protection tripped, 0 W supply fault, destructive actions.
    static func fault(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.27, blue: 0.23) : Color(red: 0.86, green: 0.15, blue: 0.15)
    }

    /// Holding / static hardware readings.
    static func neutral() -> Color { .secondary }

    static func semantic(_ mode: BrimStatusMode, scheme: ColorScheme) -> Color {
        switch mode {
        case .charging, .topUp: charging(for: scheme)
        case .sailing, .calibrating: sailing(for: scheme)
        case .autoDischarging, .discharging: discharge(for: scheme)
        case .heatProtection: fault(for: scheme)
        case .holding, .onBattery, .disabled, .unknown: neutral()
        }
    }
}

enum BrimMotion {
    static let morph: Animation = .spring(duration: 0.22, bounce: 0)
    static let tactile: Animation = .spring(duration: 0.15, bounce: 0)
    static let disclosureExpand: Animation = .spring(duration: 0.20, bounce: 0)
    static let disclosureCollapse: Animation = .easeOut(duration: 0.14)
    static let hover: Animation = .easeOut(duration: 0.12)
    static let press: Animation = .easeOut(duration: 0.10)
    static let numeric: Animation = .snappy(duration: 0.18, extraBounce: 0)
    /// Slow, breathing motion for power-flow particles and the live status dot.
    static let breath: Animation = .easeInOut(duration: 0.9)

    static func disclosure(expanding: Bool) -> Animation {
        expanding ? disclosureExpand : disclosureCollapse
    }
}

// MARK: - Typography Tokens

/// The type scale from the design spec: rounded, monospaced-digit hero numbers so a live
/// percentage never jitters the layout, and a single card-title size across every surface.
enum BrimText {
    static let heroSize: CGFloat = 36
    static let dashboardKPISize: CGFloat = 30
    static let cardTitle = Font.system(size: 13.5, weight: .semibold)
    static let controlTitle = Font.system(size: 12.5, weight: .semibold)
    static let body = Font.system(size: 11.5, weight: .medium)
    static let detail = Font.system(size: 11, weight: .regular)
    static let micro = Font.system(size: 10.5, weight: .medium)

    static func hero(_ size: CGFloat = heroSize) -> Font {
        .system(size: size, weight: .semibold, design: .rounded)
    }

    static func kpi(_ size: CGFloat = dashboardKPISize) -> Font {
        .system(size: size, weight: .semibold, design: .rounded)
    }
}

// MARK: - Cross-Version Liquid Glass Container

struct BrimGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

// MARK: - Clear Liquid Glass Card Modifier (macOS 26+ Native Clear Glass, macOS 14–15 Fallback)

struct BrimGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = BrimGlass.cardCornerRadius
    var horizontalPadding: CGFloat = 14
    var verticalPadding: CGFloat = 12
    var elevated: Bool = false
    var interactive: Bool = false
    /// Preserved for call-site compatibility; cards stay crystal-clear without muddy color washes.
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(BrimGlass.neutralFill(for: colorScheme, elevated: elevated))
            }
            .overlay {
                shape
                    .strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// Monospaced, smoothly interpolated digits for any live number.
    func brimNumericDigits() -> some View {
        self.monospacedDigit().contentTransition(.numericText())
    }

    func brimGlassCard(
        cornerRadius: CGFloat = BrimGlass.cardCornerRadius,
        horizontalPadding: CGFloat = 14,
        verticalPadding: CGFloat = 12,
        elevated: Bool = false,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(
            BrimGlassCardModifier(
                cornerRadius: cornerRadius,
                horizontalPadding: horizontalPadding,
                verticalPadding: verticalPadding,
                elevated: elevated,
                interactive: interactive,
                tint: tint
            )
        )
    }

    /// Uniform frosted-glass button style whose geometry never changes between active and inactive states.
    func brimAdaptiveGlassButton(active: Bool = false, tint: Color? = nil) -> some View {
        self.buttonStyle(BrimGlassPillButtonStyle(active: active, tint: tint ?? .accentColor))
    }
}

private struct BrimGlassPillButtonStyle: ButtonStyle {
    let active: Bool
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var horizontalPadding: CGFloat {
        switch controlSize {
        case .mini: 7
        case .small: 9
        default: 11
        }
    }

    private var verticalPadding: CGFloat {
        switch controlSize {
        case .mini: 3.5
        case .small: 4.5
        default: 6
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let cornerRadius: CGFloat = 10
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let pressed = isEnabled && configuration.isPressed
        let label = configuration.label
            .foregroundStyle(active ? Color.white : .primary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)

        Group {
            if #available(macOS 26.0, *) {
                label
                    .glassEffect(
                        active ? .regular.tint(tint.opacity(0.82)).interactive(isEnabled)
                               : .regular.interactive(isEnabled),
                        in: .rect(cornerRadius: cornerRadius)
                    )
            } else {
                label
                    .background {
                        ZStack {
                            if active {
                                shape.fill(tint.opacity(0.88))
                            } else {
                                shape.fill(BrimGlass.neutralFill(for: colorScheme, elevated: true))
                            }
                            shape.fill(Color.primary.opacity(pressed ? 0.12 : isEnabled && hovered ? 0.06 : 0))
                        }
                    }
                    .overlay {
                        if active {
                            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        } else {
                            shape.strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .onHover { hovered = $0 }
                    .animation(reduceMotion ? nil : BrimMotion.hover, value: hovered)
            }
        }
        .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
        .animation(reduceMotion ? nil : BrimMotion.press, value: pressed)
        .contentShape(shape)
        .opacity(isEnabled ? 1 : 0.42)
    }
}

struct BrimPressButtonStyle: ButtonStyle {
    let scale: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : BrimMotion.press, value: pressed)
    }
}

// MARK: - Hairline & Native Circular Glass Chrome Icon Button

struct BrimHairline: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08))
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }
}

struct BrimChromeIconButton: View {
    let symbol: String
    let help: String
    var active: Bool = false
    var size: CGFloat = 26
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            let icon = Image(systemName: symbol)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active || (isEnabled && hovered) ? .primary : .secondary)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : BrimMotion.morph, value: symbol)
                .frame(width: size, height: size)
                .contentShape(Circle())

            if #available(macOS 26.0, *) {
                icon.glassEffect(.regular.interactive(isEnabled), in: .circle)
            } else {
                icon
                    .background {
                        Circle().fill(legacyFillColor)
                    }
                    .overlay {
                        Circle().strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(active ? 0.24 : 0.14)
                                                 : Color.black.opacity(active ? 0.14 : 0.08),
                            lineWidth: 0.5
                        )
                        .opacity(active || (isEnabled && hovered) ? 1 : 0)
                    }
            }
        }
        .buttonStyle(BrimPressButtonStyle(scale: 0.94))
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : BrimMotion.hover, value: hovered)
        .opacity(isEnabled ? 1 : 0.42)
    }

    private var legacyFillColor: Color {
        if active {
            return colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10)
        }
        if isEnabled && hovered {
            return colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
        }
        return .clear
    }
}

// MARK: - Unified Custom Window Header (Integrated with macOS Traffic Lights)

struct BrimWindowHeader<Center: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var includeTrafficLightInset: Bool = true
    @ViewBuilder let center: () -> Center
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                BrimGlyphMark(size: 15)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .padding(.leading, includeTrafficLightInset ? BrimGlass.trafficLightInset : 16)

            Spacer(minLength: 8)
            center()
            Spacer(minLength: 8)

            BrimGlassGroup(spacing: 6) {
                HStack(spacing: 8) {
                    trailing()
                }
            }
            .padding(.trailing, 16)
        }
        .frame(height: BrimGlass.windowHeaderHeight)
        .background {
            Color.clear
                .overlay {
                    WindowTitleDragArea().allowsHitTesting(true)
                }
        }
        .overlay(alignment: .bottom) { BrimHairline() }
    }
}

extension BrimWindowHeader where Center == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        includeTrafficLightInset: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.includeTrafficLightInset = includeTrafficLightInset
        self.center = { EmptyView() }
        self.trailing = trailing
    }
}

extension BrimWindowHeader where Center == EmptyView, Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, includeTrafficLightInset: Bool = true) {
        self.title = title
        self.subtitle = subtitle
        self.includeTrafficLightInset = includeTrafficLightInset
        self.center = { EmptyView() }
        self.trailing = { EmptyView() }
    }
}

// MARK: - Minimal Monochrome Brand Mark

struct BrimGlyphMark: View {
    var size: CGFloat = 16
    var accent: Color = .primary

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.20), lineWidth: max(1.5, size * 0.12))
            Circle()
                .trim(from: 0, to: 0.80)
                .stroke(accent.opacity(0.90), style: StrokeStyle(lineWidth: max(1.5, size * 0.12), lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "bolt.fill")
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.primary.opacity(0.92))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Window Drag Helpers & Glass Backdrop

struct WindowTitleDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragRegionView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragRegionView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

final class GlassWindowBackdrop: NSVisualEffectView {
    init(material: NSVisualEffectView.Material = .underWindowBackground, frame: NSRect = .zero) {
        super.init(frame: frame)
        self.material = material
        self.blendingMode = .behindWindow
        self.state = .followsWindowActiveState
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - System Thermal Pressure Helper

extension ProcessInfo.ThermalState {
    func brimLabel(_ strings: BrimL10n) -> String {
        switch self {
        case .nominal: strings.t("Nominal", "正常")
        case .fair: strings.t("Fair", "温和")
        case .serious: strings.t("Serious", "偏热")
        case .critical: strings.t("Critical", "过热")
        @unknown default: strings.status.unknown
        }
    }

    var brimColor: Color {
        switch self {
        case .nominal: .secondary
        case .fair: .orange
        case .serious, .critical: .red
        @unknown default: .secondary
        }
    }
}

// MARK: - Human-Readable Plain-Language Status Explainer (AlDente-style)

extension BrimL10n {
    func statusTitle(_ mode: BrimStatusMode, native: Bool) -> String {
        if native && (mode == .holding || mode == .sailing) {
            return t("macOS Managed", "macOS 管理中")
        }
        return status.mode(mode)
    }
}

extension TelemetryState {
    // A typical macOS recovery window for display only. Brim cannot set its lower edge.
    var nativeChargeRange: String { "\(max(0, upperLimit - 5))–\(upperLimit)%" }

    func nativeStatusExplanation(mode: BrimStatusMode, power: PowerTelemetry?, strings: BrimL10n,
                                 includeLoadAdvice: Bool = false) -> String {
        let deficit = smart?.deficit == true || (power.map {
            mode == .sailing && $0.calculations.acPower > 0 && $0.calculations.systemPower > $0.calculations.acPower + 1
        } ?? false)
        var details: [String] = []
        if mode == .holding && !deficit {
            details.append(strings.t("The adapter powers your Mac while the battery waits for macOS to top up.",
                                     "适配器为 Mac 供电，电池等待 macOS 补电。"))
        }
        details.append(nativeLimitExplanation(strings: strings))
        if deficit || includeLoadAdvice {
            details.append(nativeLoadExplanation(deficit: deficit, strings: strings))
        }
        return details.joined(separator: "\n")
    }

    private func nativeLimitExplanation(strings: BrimL10n) -> String {
        strings.t(
            "macOS enforces a \(upperLimit)% ceiling and usually tops up about 5 percentage points below it. Fluctuating around \(nativeChargeRange) and seeing “Not Charging” is normal.",
            "macOS 将充电上限设为 \(upperLimit)%，通常在电量比上限低约 5 个百分点时补电。电量在 \(nativeChargeRange) 左右波动、显示「未充电」都属正常。"
        )
    }

    private func nativeLoadExplanation(deficit: Bool, strings: BrimL10n) -> String {
        let load = deficit
            ? strings.t("Your Mac is drawing more power than the adapter supplies. The battery is making up the difference.",
                        "当前系统负载超过适配器输出，电池正在补足差额。")
            : strings.t("When your Mac needs more power than the adapter supplies, the battery makes up the difference.",
                        "当系统负载超过适配器输出时，电池会补足差额。")
        return load + strings.t(
            " Charge can fall below this range, then return to \(upperLimit)% as load drops. A higher-wattage adapter can help with sustained heavy loads.",
            "电量可能跌出这个范围，负载下降后会回充至 \(upperLimit)%。长时间高负载时，使用更高功率的适配器会有帮助。"
        )
    }

    func plainStatusExplanation(power: PowerTelemetry?, hasCalibration: Bool, strings: BrimL10n) -> String {
        let mode = displayStatusMode(battery: power?.battery, hasCalibration: hasCalibration)
        if chargeControlMode == .native, mode == .holding || mode == .sailing {
            return nativeStatusExplanation(mode: mode, power: power, strings: strings)
        }
        let adapterName = power?.adapter.ratedWatts.map { "\($0)W" } ?? strings.t("AC adapter", "电源适配器")
        switch mode {
        case .holding:
            return strings.t(
                "On AC power — running directly on \(adapterName), zero battery wear.",
                "电源直供中，正由 \(adapterName) 供电，电池零损耗。"
            )
        case .sailing:
            return strings.t(
                "Sailing between \(lowerLimit)% and \(upperLimit)% to reduce micro-cycles.",
                "正处于 \(lowerLimit)%–\(upperLimit)% 巡航区间，暂不补电以保护寿命。"
            )
        case .charging:
            return strings.t(
                "Charging toward your \(upperLimit)% limit.",
                "正在充电，达到 \(upperLimit)% 后将自动切换直供电。"
            )
        case .topUp:
            return strings.t(
                "Topping up to 100% once; \(upperLimit)% limit will resume automatically.",
                "正在单次充满至 100%，结束后自动恢复 \(upperLimit)% 限充。"
            )
        case .autoDischarging:
            return strings.t(
                "Automatically discharging on battery down to \(upperLimit)%.",
                "电量高于上限，正自动切换电池放电至 \(upperLimit)%。"
            )
        case .discharging:
            return strings.t(
                "Adapter paused — running on battery power while plugged in.",
                "已暂停适配器输入，当前由电池供电。"
            )
        case .heatProtection:
            let limitText = config?.heatProtectionThresholdC.map { "\(Int($0.rounded()))°C" } ?? "35°C"
            return strings.t(
                "Charging paused because battery temperature exceeded \(limitText).",
                "电池温度已超过 \(limitText) 保护阈值，已自动暂停充电。"
            )
        case .calibrating:
            return strings.t(
                "Calibration cycle in progress to keep battery reporting accurate.",
                "正在执行完整电池校准循环，以保持系统电量读数准确。"
            )
        case .onBattery:
            return strings.t(
                "Running on battery power. Charge limit applies when plugged in.",
                "正在使用电池供电，接入电源后将自动执行 \(upperLimit)% 限充。"
            )
        case .disabled:
            if chargeControlPaused {
                return strings.t(
                    "Charge limit is temporarily paused.",
                    "充电上限保护已临时暂停。"
                )
            }
            return strings.t(
                "No charge limit set (100%). macOS manages charging normally.",
                "当前上限为 100%（不限充），由 macOS 正常管理充电。"
            )
        case .unknown:
            return pluggedIn == true
                ? strings.t("Connected to external power.", "已连接外部电源。")
                : strings.t("Monitoring battery status.", "正在监测电池状态。")
        }
    }
}
