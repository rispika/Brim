import AppKit
import BrimCore
import SwiftUI

struct ChargeLimitSliderView: View {
    let actions: PopoverActions
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDragging = false

    private var store: BrimStore { actions.store }
    private var limits: [Int] { store.availableLimits }
    private var limit: Int { store.pendingLimit ?? state.upperLimit }
    private var sailingDelta: Int { max(0, state.upperLimit - state.lowerLimit) }
    private var showsSailing: Bool { sailingDelta > 0 && state.chargeControlMode != .native }
    private var canAdjust: Bool { disabledReason == nil && !actions.isBusy }
    private var accentColor: Color {
        state.presentation(battery: battery, hasCalibration: actions.hasCalibration, strings: strings).color
    }

    private var disabledReason: String? {
        if actions.hasCalibration { return strings.t("Calibration is managing the charge limit.", "校准正在管理充电上限。") }
        if !state.capabilities.chargingControl { return strings.t("Charge control is unavailable on this Mac.", "此 Mac 不支持充电控制。") }
        if state.chargeControlPaused { return strings.t("Charge control is temporarily paused.", "充电控制已临时暂停。") }
        if limits.count < 2 { return strings.t("No adjustable limits in this mode.", "当前模式下没有可调上限。") }
        return nil
    }

    private var canRecharge: Bool {
        guard canAdjust, store.canQuickTopUp, !actions.isToppingUpToFull,
              let charge = state.currentCharge ?? battery?.systemChargePercent else { return false }
        return charge < state.upperLimit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(strings.dashboard.chargeLimit)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                if showsSailing {
                    Text("\(max(0, limit - sailingDelta))–\(limit)%")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                if store.pendingLimit != nil {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .help(strings.t("Applying charge limit", "正在应用充电上限"))
                }
                Text("\(limit)%")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(canAdjust ? .primary : .secondary)
                    .monospacedDigit()
            }

            track

            if let disabledReason {
                Text(disabledReason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else if showsSailing {
                Text(strings.t("Double-click track to charge once to \(limit)%", "双击滑轨可立即单次回充至 \(limit)%"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .brimGlassCard(horizontalPadding: 14, verticalPadding: 11)
    }

    private var track: some View {
        GeometryReader { geometry in
            let thumbSize: CGFloat = 18
            let trackHeight: CGFloat = 8
            let inset = thumbSize / 2
            let width = max(1, geometry.size.width - thumbSize)
            let upper = width * fraction(limit)
            let lower = width * fraction(limit - sailingDelta)

            ZStack(alignment: .leading) {
                // Frosted recessed track
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09))
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    .frame(width: width, height: trackHeight)
                    .offset(x: inset)

                // Active filled range
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                accentColor.opacity(canAdjust ? 0.55 : 0.22),
                                accentColor.opacity(canAdjust ? 0.95 : 0.35),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(trackHeight, upper), height: trackHeight)
                    .offset(x: inset)

                // Sailing range highlight band
                if showsSailing {
                    Capsule()
                        .fill(Color.blue.opacity(canAdjust ? 0.85 : 0.35))
                        .frame(width: max(0, upper - lower), height: trackHeight)
                        .offset(x: inset + lower)
                }

                // Only draw discrete ticks when there are a small number of hardware steps (never 90 dense dots!).
                if limits.count <= 12 {
                    ForEach(limits, id: \.self) { tick in
                        Circle()
                            .fill(Color.primary.opacity(0.32))
                            .frame(width: 3, height: 3)
                            .offset(x: inset + width * fraction(tick) - 1.5)
                    }
                }

                // Tactile glass thumb
                Circle()
                    .fill(colorScheme == .dark ? Color(white: 0.95) : Color.white)
                    .overlay {
                        Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 0.6)
                    }
                    .shadow(color: .black.opacity(isDragging ? 0.35 : 0.22), radius: isDragging ? 4 : 2.5, y: 1.5)
                    .frame(width: thumbSize, height: thumbSize)
                    .scaleEffect(isDragging ? 1.08 : 1.0)
                    .animation(.easeOut(duration: 0.12), value: isDragging)
                    .opacity(canAdjust ? 1 : 0.5)
                    .offset(x: upper)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2)
                    .exclusively(before: SpatialTapGesture())
                    .onEnded { result in
                        switch result {
                        case .first: recharge()
                        case .second(let tap): select(at: (tap.location.x - inset) / width)
                        }
                    }
                    .simultaneously(
                        with: DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                isDragging = true
                                select(at: (value.location.x - inset) / width)
                            }
                            .onEnded { _ in
                                isDragging = false
                            }
                    )
            )
        }
        .frame(height: 24)
        .focusable(canAdjust)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            switch direction {
            case .right, .up: step(increasing: true)
            case .left, .down: step(increasing: false)
            @unknown default: break
            }
        }
        .disabled(!canAdjust)
        .help(canRecharge ? strings.t("Double-click to charge once to the limit", "双击单次充电至上限")
              : disabledReason ?? strings.t("Adjust charge limit", "调整充电上限"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.dashboard.chargeLimit)
        .accessibilityValue(strings.t("\(limit) percent", "\(limit)%"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(increasing: true)
            case .decrement: step(increasing: false)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text(strings.t("Charge once to limit", "单次充电至上限")), recharge)
    }

    private func fraction(_ value: Int) -> CGFloat {
        guard let minimum = limits.first, let maximum = limits.last, minimum < maximum else {
            return CGFloat(min(max(value, 0), 100)) / 100
        }
        return CGFloat(min(max(value, minimum), maximum) - minimum) / CGFloat(maximum - minimum)
    }

    private func select(at fraction: CGFloat) {
        guard canAdjust, let minimum = limits.first, let maximum = limits.last else { return }
        let position = CGFloat(minimum) + min(max(fraction, 0), 1) * CGFloat(maximum - minimum)
        if let snapped = limits.min(by: { abs(CGFloat($0) - position) < abs(CGFloat($1) - position) }) {
            apply(snapped)
        }
    }

    private func step(increasing: Bool) {
        let next = increasing ? limits.first { $0 > limit } : limits.last { $0 < limit }
        if let next { apply(next) }
    }

    private func apply(_ value: Int) {
        guard canAdjust, value != limit else { return }
        actions.clearFeedback()
        store.scheduleLimit(value)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func recharge() {
        guard canRecharge else { return }
        actions.clearFeedback()
        store.chargeOnceToLimit()
    }
}
