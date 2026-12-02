import AppKit
import BrimCore
import SwiftUI

// MARK: - Brim Liquid Glass Design System
//
// Shared visual tokens and surfaces used across the Popover, Dashboard, Settings,
// and Onboarding windows. Keeps one disciplined accent per state, crisp translucent
// glass layering, specular hairline rims, and zero generic card clutter.

enum BrimGlass {
    static let panelWidth: CGFloat = 344
    static let panelCornerRadius: CGFloat = 18
    static let cardCornerRadius: CGFloat = 13
    static let controlCornerRadius: CGFloat = 10
    static let windowHeaderHeight: CGFloat = 48
    /// Left clearance on full-size-content macOS windows for the close/min/zoom traffic lights.
    static let trafficLightInset: CGFloat = 78

    static func specularRim(for scheme: ColorScheme, emphasis: Double = 1.0) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.22 * emphasis),
                    Color.white.opacity(0.08 * emphasis),
                    Color.white.opacity(0.04 * emphasis),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.85 * emphasis),
                Color.black.opacity(0.08 * emphasis),
                Color.black.opacity(0.06 * emphasis),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static func surfaceWash(for scheme: ColorScheme, elevated: Bool = false) -> LinearGradient {
        if scheme == .dark {
            let top = elevated ? 0.11 : 0.075
            let bottom = elevated ? 0.045 : 0.028
            return LinearGradient(
                colors: [Color.white.opacity(top), Color.white.opacity(bottom)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        let top = elevated ? 0.72 : 0.56
        let bottom = elevated ? 0.50 : 0.36
        return LinearGradient(
            colors: [Color.white.opacity(top), Color.white.opacity(bottom)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Glass Card Modifier

struct BrimGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = BrimGlass.cardCornerRadius
    var horizontalPadding: CGFloat = 14
    var verticalPadding: CGFloat = 12
    var elevated: Bool = false
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(elevated ? .thinMaterial : .ultraThinMaterial)
                    shape.fill(BrimGlass.surfaceWash(for: colorScheme, elevated: elevated))
                    if let tint {
                        shape.fill(
                            LinearGradient(
                                colors: [tint.opacity(colorScheme == .dark ? 0.14 : 0.08), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
            }
            .overlay {
                shape
                    .strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.6)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.055),
                radius: elevated ? 10 : 5,
                y: elevated ? 4 : 2
            )
    }
}

extension View {
    func brimGlassCard(
        cornerRadius: CGFloat = BrimGlass.cardCornerRadius,
        horizontalPadding: CGFloat = 14,
        verticalPadding: CGFloat = 12,
        elevated: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(
            BrimGlassCardModifier(
                cornerRadius: cornerRadius,
                horizontalPadding: horizontalPadding,
                verticalPadding: verticalPadding,
                elevated: elevated,
                tint: tint
            )
        )
    }
}

// MARK: - Hairline & Subtle Chrome Icon Button

struct BrimHairline: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08))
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

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : (hovered ? .primary : .secondary))
                .frame(width: size, height: size)
                .background {
                    Circle().fill(fillColor)
                }
                .overlay {
                    if active || hovered {
                        Circle().strokeBorder(
                            active
                                ? Color.accentColor.opacity(0.32)
                                : (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)),
                            lineWidth: 0.6
                        )
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovered = $0 }
    }

    private var fillColor: Color {
        if active { return Color.accentColor.opacity(0.16) }
        if hovered { return colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06) }
        return .clear
    }
}

struct BrimGlassSegmentStyle: ButtonStyle {
    let selected: Bool
    var horizontalPadding: CGFloat = 10
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? .primary : .secondary)
            .monospacedDigit()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 4)
            .background {
                if selected || (isEnabled && configuration.isPressed) {
                    Capsule()
                        .fill(Color.primary.opacity(0.13))
                        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
    }
}

extension View {
    func brimGlassSegments() -> some View {
        padding(3)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6) }
    }
}

// MARK: - Unified Custom Window Header (Integrated with macOS Traffic Lights)

struct BrimWindowHeader<Center: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var includeTrafficLightInset: Bool = true
    @ViewBuilder let center: () -> Center
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                BrimGlyphMark(size: 16)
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

            HStack(spacing: 8) {
                trailing()
            }
            .padding(.trailing, 16)
        }
        .frame(height: BrimGlass.windowHeaderHeight)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [
                        colorScheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.55),
                        Color.clear,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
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

// MARK: - Minimal Precision Brand Mark (80% Brim Ring)

struct BrimGlyphMark: View {
    var size: CGFloat = 17
    var accent: Color = Color(red: 0.16, green: 0.80, blue: 0.64)

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.14), lineWidth: max(1.6, size * 0.13))
            Circle()
                .trim(from: 0, to: 0.80)
                .stroke(accent, style: StrokeStyle(lineWidth: max(1.6, size * 0.13), lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "bolt.fill")
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.primary.opacity(0.88))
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

// MARK: - Human-Readable Plain-Language Status Explainer (AlDente-style)

extension TelemetryState {
    func plainStatusExplanation(power: PowerTelemetry?, hasCalibration: Bool, strings: BrimL10n) -> String {
        let mode = displayStatusMode(battery: power?.battery, hasCalibration: hasCalibration)
        let adapterName = power?.adapter.ratedWatts.map { "\($0)W" } ?? strings.t("AC adapter", "电源适配器")
        if let target = config?.chargeOnceTarget, (1..<100).contains(target),
           mode == .charging || mode == .topUp {
            return strings.t(
                "Charging to \(target)% once. The \(upperLimit)% limit resumes afterward.",
                "正在单次充电至 \(target)%，之后将恢复 \(upperLimit)% 的充电上限。"
            )
        }
        switch mode {
        case .holding:
            return strings.t(
                "Limit reached (\(upperLimit)%). Running directly on \(adapterName) power.",
                "已达 \(upperLimit)% 上限，正由 \(adapterName) 直供电，电池零损耗。"
            )
        case .sailing:
            return strings.t(
                "Sailing between \(lowerLimit)% and \(upperLimit)% to reduce micro-cycles.",
                "正处于 \(lowerLimit)%–\(upperLimit)% 航行区间，暂不补电以保护寿命。"
            )
        case .charging:
            return strings.t(
                "Charging toward your \(upperLimit)% limit.",
                "正在充电，达到 \(upperLimit)% 后将自动切换直供电。"
            )
        case .topUp:
            return strings.t(
                "Topping up to 100% once; \(upperLimit)% limit will resume automatically.",
                "正在单次充满至 100%，充满后将自动恢复 \(upperLimit)% 限充。"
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
            return strings.t(
                "Charge limit is temporarily paused.",
                "充电上限保护已临时暂停。"
            )
        case .unknown:
            return pluggedIn == true
                ? strings.t("Connected to external power.", "已连接外部电源。")
                : strings.t("Monitoring battery status.", "正在监测电池状态。")
        }
    }
}
