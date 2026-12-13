import AppKit
import BrimCore
import SwiftUI

/// The precision dual-scale charge-limit slider from the 2.0 design system.
///
/// One 7 pt track carries four readings at once:
/// - the live charge level drawn as a solid fill,
/// - the sailing lane `[lower…upper]` as a tinted band when Sailing Mode is on,
/// - the draggable limit handle, and
/// - ticks anchored to the available range, with the recommended 80% mark highlighted.
///
/// While dragging, a floating percentage bubble rides above the handle so the value is readable
/// without hunting for the label; near 60 / 80 / 100 the handle snaps with an alignment haptic.
struct ChargeLimitSliderView: View {
    let actions: PopoverActions
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var dragDraft: Double?
    @State private var isDragging = false

    private var store: BrimStore { actions.store }
    private var limits: [Int] { store.availableLimits }
    private var limit: Int { store.pendingLimit ?? state.upperLimit }
    private var displayedLimit: Int { dragDraft.map { snap(Int($0.rounded())) } ?? limit }
    private var sailingDelta: Int { max(0, state.upperLimit - state.lowerLimit) }
    private var showsSailing: Bool { sailingDelta > 0 && state.chargeControlMode != .native }
    private var canAdjust: Bool { disabledReason == nil && !actions.isBusy }
    private var currentCharge: Int? { state.currentCharge ?? battery?.systemChargePercent }

    private var range: ClosedRange<Double> {
        let lower = Double(limits.first ?? 20)
        let upper = Double(limits.last ?? 100)
        return lower...upper
    }

    private var disabledReason: String? {
        if actions.hasCalibration {
            return strings.t("Calibration is managing the charge limit.",
                             "校准正在管理充电上限。")
        }
        if !state.capabilities.chargingControl {
            return strings.t("Charge control is unavailable on this Mac.", "此 Mac 不支持充电控制。")
        }
        if state.chargeControlPaused {
            return strings.t("Charge control is temporarily paused.", "充电控制已临时暂停。")
        }
        if limits.count < 2 {
            return strings.t("No adjustable limits in this mode.", "当前模式下没有可调上限。")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            slider
            ChargeLimitTickRow(range: range, limits: limits, strings: strings, canAdjust: canAdjust) {
                let value = snap($0)
                withAnimation(reduceMotion ? nil : BrimMotion.tactile) {
                    apply(value)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text(strings.dashboard.chargeLimit)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()

            if showsSailing {
                sailingBadge
            }

            Spacer(minLength: 4)

            Text("\(displayedLimit)%")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(canAdjust ? .primary : .secondary)
                .brimNumericDigits()
                .animation(reduceMotion || isDragging ? nil : BrimMotion.numeric, value: displayedLimit)
                .fixedSize()
                .accessibilityHidden(true)

            if store.pendingLimit != nil {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                    .help(strings.t("Applying charge limit", "正在应用充电上限"))
            }
        }
        .help(disabledReason ?? "")
    }

    private var sailingBadge: some View {
        let lower = max(0, displayedLimit - sailingDelta)
        return HStack(spacing: 4) {
            Image(systemName: "wind")
                .font(.system(size: 9, weight: .semibold))
                .accessibilityHidden(true)
            Text("\(lower)–\(displayedLimit)%")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(BrimPalette.sailing(for: colorScheme))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            BrimPalette.sailing(for: colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.12),
            in: Capsule()
        )
        .accessibilityLabel(strings.t("Sailing lane \(lower) to \(displayedLimit) percent",
                                       "巡航区间 \(lower)% 至 \(displayedLimit)%"))
    }

    // MARK: Track

    private var slider: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let handleX = trackPosition(for: Double(displayedLimit), in: range, width: width)
            let lowerX = showsSailing
                ? trackPosition(for: Double(displayedLimit) - Double(sailingDelta), in: range, width: width)
                : handleX
            let chargeX = currentCharge.map { trackPosition(for: Double($0), in: range, width: width) }
            let sailingColor = BrimPalette.sailing(for: colorScheme)

            ZStack(alignment: .leading) {
                // Base groove
                Capsule()
                    .fill(BrimGlass.insetFill(for: colorScheme))
                    .frame(height: 7)

                // Live charge fill
                if let chargeX {
                    Capsule()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16))
                        .frame(width: max(3, chargeX), height: 7)
                }

                Capsule()
                    .fill(canAdjust ? Color.primary.opacity(colorScheme == .dark ? 0.55 : 0.34)
                                     : Color.primary.opacity(0.18))
                    .frame(width: lowerX, height: 7)

                // Keep the sailing tint above both fills.
                if showsSailing && handleX > lowerX {
                    Capsule()
                        .fill(sailingColor.opacity(colorScheme == .dark ? 0.34 : 0.26))
                        .overlay {
                            Capsule().strokeBorder(sailingColor.opacity(0.55), lineWidth: 0.8)
                        }
                        .frame(width: handleX - lowerX, height: 7)
                        .offset(x: lowerX)
                }

                if limits.contains(80) {
                    let notchX = trackPosition(for: 80, in: range, width: width)
                    Capsule()
                        .fill(BrimPalette.charging(for: colorScheme).opacity(0.75))
                        .frame(width: 2, height: 9)
                        .offset(x: max(0, min(width - 2, notchX - 1)))
                        .accessibilityHidden(true)
                }

                // Current charge cursor
                if let chargeX {
                    Capsule()
                        .fill(Color.primary.opacity(0.65))
                        .frame(width: 2, height: 13)
                        .offset(x: max(0, min(width - 2, chargeX - 1)))
                        .accessibilityHidden(true)
                }

                handle
                    .offset(x: max(0, min(width - 18, handleX - 9)))
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .gesture(dragGesture(width: width), including: canAdjust ? .all : .none)
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel(strings.dashboard.chargeLimit)
        .accessibilityValue(strings.t("\(displayedLimit) percent", "\(displayedLimit)%"))
        .accessibilityHint(disabledReason ?? strings.t("Adjust with the arrow keys.",
                                                      "可用方向键调整。"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(up: true)
            case .decrement: step(up: false)
            @unknown default: break
            }
        }
    }

    private var handle: some View {
        ZStack {
            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.20), radius: 2.5, y: 0.8)
            Circle()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            Circle()
                .fill(Color.black.opacity(canAdjust ? 0.75 : 0.45))
                .padding(5)
        }
        .frame(width: 18, height: 18)
        .scaleEffect(isDragging && !reduceMotion ? 1.08 : 1)
        .overlay(alignment: .top) {
            if isDragging {
                Text("\(displayedLimit)%")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5) }
                    .fixedSize()
                    .offset(y: -22)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : BrimMotion.tactile, value: isDragging)
        .accessibilityHidden(true)
    }

    private func value(atX x: CGFloat, width: CGFloat) -> Double {
        let fraction = min(max(x / max(1, width), 0), 1)
        return range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                let raw = value(atX: gesture.location.x, width: width)
                let snapped = snap(Int(raw.rounded()))
                if !isDragging {
                    isDragging = true
                    dragDraft = Double(snapped)
                    return
                }
                if snap(Int((dragDraft ?? raw).rounded())) != snapped {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                dragDraft = Double(snapped)
            }
            .onEnded { gesture in
                let raw = value(atX: gesture.location.x, width: width)
                let snapped = snap(Int(raw.rounded()))
                isDragging = false
                dragDraft = nil
                apply(snapped)
            }
    }

    private func step(up: Bool) {
        guard canAdjust, let index = limits.firstIndex(of: limit) else { return }
        let next = up ? min(index + 1, limits.count - 1) : max(index - 1, 0)
        apply(limits[next])
    }

    private func snap(_ value: Int) -> Int {
        limits.min(by: { abs($0 - value) < abs($1 - value) }) ?? value
    }

    private func apply(_ value: Int) {
        guard canAdjust, value != limit else { return }
        actions.clearFeedback()
        store.scheduleLimit(value)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

struct ChargeLimitTickRow: View {
    let range: ClosedRange<Double>
    var limits: [Int] = []
    let strings: BrimL10n
    let canAdjust: Bool
    let apply: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var ticks: [Int] {
        let lower = Int(range.lowerBound)
        let upper = Int(range.upperBound)
        let supported = Set(limits.filter { (lower...upper).contains($0) }).sorted()
        if !supported.isEmpty && supported.count < upper - lower + 1 {
            guard supported.count > 5 else { return supported }
            let last = supported.count - 1
            var stops = (0...4).map { supported[Int((Double(last * $0) / 4).rounded())] }
            if supported.contains(80), !stops.contains(80),
               let nearest = (1...3).min(by: { abs(stops[$0] - 80) < abs(stops[$1] - 80) }) {
                stops[nearest] = 80
            }
            return stops.sorted()
        }
        let middle = lower <= 10 ? 50 : 60
        return Set([lower, middle, 80, upper].filter { (lower...upper).contains($0) }).sorted()
    }

    private var recommendedHelp: String {
        strings.t("80% · Recommended for daily desk use", "80% · 日常插电推荐上限")
    }

    var body: some View {
        ChargeLimitTickLayout(range: range, ticks: ticks) {
            ForEach(ticks, id: \.self) { tick in
                let recommended = tick == 80
                Button {
                    apply(tick)
                } label: {
                    Text(recommended ? "\(tick)% ★" : "\(tick)%")
                        .font(.system(size: 10, weight: recommended ? .semibold : .medium))
                        .monospacedDigit()
                        .foregroundStyle(recommended ? BrimPalette.charging(for: colorScheme) : .secondary)
                        .fixedSize()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(!canAdjust)
                .help(recommended ? recommendedHelp : strings.t("Set limit to \(tick)%", "将上限设为 \(tick)%"))
                .accessibilityLabel(strings.dashboard.chargeLimit)
                .accessibilityValue(strings.t("\(tick) percent", "\(tick)%"))
                .accessibilityHint(recommended ? recommendedHelp : "")
            }
        }
    }
}

private struct ChargeLimitTickLayout: Layout {
    let range: ClosedRange<Double>
    let ticks: [Int]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width }, height: 16)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let dimensions = subviews.map { $0.dimensions(in: .unspecified) }
        let ascent = dimensions.map { $0[.firstTextBaseline] }.max() ?? 0
        let descent = dimensions.map { $0.height - $0[.firstTextBaseline] }.max() ?? 0
        let baseline = bounds.midY + (ascent - descent) / 2

        for (index, subview) in subviews.enumerated() {
            let size = dimensions[index]
            let position = trackPosition(for: Double(ticks[index]), in: range, width: bounds.width)
            let left = max(0, min(bounds.width - size.width, position - size.width / 2))
            subview.place(at: CGPoint(x: bounds.minX + left, y: baseline - size[.firstTextBaseline]),
                          anchor: .topLeading, proposal: .unspecified)
        }
    }
}

private func trackPosition(for value: Double, in range: ClosedRange<Double>, width: CGFloat) -> CGFloat {
    let clamped = min(max(value, range.lowerBound), range.upperBound)
    return CGFloat((clamped - range.lowerBound) / max(1, range.upperBound - range.lowerBound)) * width
}
