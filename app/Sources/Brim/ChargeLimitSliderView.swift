import AppKit
import BrimCore
import SwiftUI

/// The precision dual-scale charge-limit slider from the 2.0 design system.
///
/// One 7 pt track carries four readings at once:
/// - the live charge level drawn as a solid fill,
/// - the sailing lane `[lower…upper]` as a tinted band when Sailing Mode is on,
/// - the draggable limit handle, and
/// - micro ticks at 20 / 60 / 80 / 100 with the 80% golden mark highlighted.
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
        return lower...max(lower + 1, upper)
    }

    private var ticks: [Int] {
        [20, 60, 80, 100].filter { range.contains(Double($0)) }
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
            tickRow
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
                .animation(reduceMotion ? nil : BrimMotion.numeric, value: displayedLimit)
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
            let handleX = x(for: Double(displayedLimit), width: width)
            let chargeX = currentCharge.map { x(for: Double($0), width: width) }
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

                // Sailing lane [lower…upper]
                if showsSailing {
                    let lower = max(range.lowerBound, Double(displayedLimit) - Double(sailingDelta))
                    let lowerX = x(for: lower, width: width)
                    Capsule()
                        .fill(sailingColor.opacity(colorScheme == .dark ? 0.34 : 0.26))
                        .overlay {
                            Capsule().strokeBorder(sailingColor.opacity(0.55), lineWidth: 0.8)
                        }
                        .frame(width: max(2, handleX - lowerX), height: 7)
                        .offset(x: lowerX)
                }

                // Filled portion up to the limit
                Capsule()
                    .fill(canAdjust ? Color.primary.opacity(colorScheme == .dark ? 0.55 : 0.34)
                                     : Color.primary.opacity(0.18))
                    .frame(width: max(3, handleX), height: 7)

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
                .fill(canAdjust ? Color.primary.opacity(0.85) : Color.primary.opacity(0.35))
                .padding(5)
        }
        .frame(width: 18, height: 18)
        .scaleEffect(isDragging ? 1.08 : 1)
        .animation(reduceMotion ? nil : BrimMotion.tactile, value: isDragging)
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
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHidden(true)
    }

    /// Two deliberate lines: the numeric ticks sit on the track's own scale, and the golden
    /// recommendation gets its own baseline so a long English label never collides with `100%`.
    private var tickRow: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .topLeading) {
                ForEach(ticks.filter { $0 != 80 }, id: \.self) { tick in
                    tickButton(tick) { isGolden in
                        Text("\(tick)%")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .offset(x: tickOffset(for: tick, width: width, label: "\(tick)%"), y: 0)
                }

                if ticks.contains(80) {
                    tickButton(80) { _ in
                        HStack(spacing: 4) {
                            Text("80%")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("·")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                            Text(strings.t("Recommended", "推荐"))
                                .font(.system(size: 10, weight: .medium))
                        }
                        .monospacedDigit()
                        .foregroundStyle(BrimPalette.charging(for: colorScheme))
                        .fixedSize()
                    }
                    .offset(x: centeredOffset(for: 80, width: width,
                                              labelWidth: goldenLabelWidth), y: 13)
                }
            }
        }
        .frame(height: 25)
    }

    private var goldenLabelWidth: CGFloat {
        strings.isChinese ? 74 : 112
    }

    private func tickButton<Label: View>(
        _ tick: Int, @ViewBuilder label: @escaping (Bool) -> Label
    ) -> some View {
        Button {
            apply(snap(tick))
        } label: {
            label(tick == 80).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!canAdjust)
        .help(strings.t("Set limit to \(tick)%", "将上限设为 \(tick)%"))
        .accessibilityLabel(strings.dashboard.chargeLimit)
        .accessibilityValue(strings.t("\(tick) percent", "\(tick)%"))
    }

    /// Center a label on its tick, then keep it inside the card.
    private func centeredOffset(for tick: Int, width: CGFloat, labelWidth: CGFloat) -> CGFloat {
        let raw = x(for: Double(tick), width: width) - labelWidth / 2
        return min(max(0, raw), max(0, width - labelWidth))
    }

    private func tickOffset(for tick: Int, width: CGFloat, label: String) -> CGFloat {
        let labelWidth: CGFloat = CGFloat(label.count) * 6.2 + 4
        let raw = x(for: Double(tick), width: width) - labelWidth / 2
        return min(max(0, raw), max(0, width - labelWidth))
    }

    private func x(for value: Double, width: CGFloat) -> CGFloat {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let fraction = (clamped - range.lowerBound) / (range.upperBound - range.lowerBound)
        return CGFloat(fraction) * width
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
