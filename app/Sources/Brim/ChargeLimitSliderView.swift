import AppKit
import BrimCore
import SwiftUI

struct ChargeLimitSliderView: View {
    let actions: PopoverActions
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n

    private var store: BrimStore { actions.store }
    private var limits: [Int] { store.availableLimits }
    private var limit: Int { store.pendingLimit ?? state.upperLimit }
    private var sailingDelta: Int { max(0, state.upperLimit - state.lowerLimit) }
    private var showsSailing: Bool { sailingDelta > 0 && state.chargeControlMode != .native }
    private var canAdjust: Bool { disabledReason == nil && !actions.isBusy }

    private var disabledReason: String? {
        if actions.hasCalibration { return strings.t("Calibration is managing the charge limit.", "校准正在管理充电上限。") }
        if !state.capabilities.chargingControl { return strings.dashboard.chargeControlUnavailable }
        if state.chargeControlPaused { return strings.t("Charge control is temporarily paused.", "充电控制已暂时暂停。") }
        if limits.count < 2 { return strings.t("There are no adjustable limits in this mode.", "此模式下无法调整充电上限。") }
        return nil
    }

    private var canRecharge: Bool {
        guard canAdjust, store.canQuickTopUp, !actions.isToppingUpToFull,
              let charge = state.currentCharge ?? battery?.systemChargePercent else { return false }
        return charge < state.upperLimit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(strings.dashboard.chargeLimit)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if store.pendingLimit != nil {
                    Image(systemName: "clock")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .help(strings.t("Applying charge limit", "正在应用充电上限"))
                        .accessibilityLabel(strings.t("Applying charge limit", "正在应用充电上限"))
                }
                Text("\(limit)%")
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
            }
            track
            if let disabledReason {
                Text(disabledReason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if showsSailing {
                Label("\(strings.status.sailing) \(max(0, limit - sailingDelta))–\(limit)%", systemImage: "wind")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 2)
    }

    private var track: some View {
        GeometryReader { geometry in
            let thumbSize: CGFloat = 16
            let inset = thumbSize / 2
            let width = max(1, geometry.size.width - thumbSize)
            let upper = width * fraction(limit)
            let lower = width * fraction(limit - sailingDelta)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.10))
                    .frame(width: width, height: 5)
                    .offset(x: inset)
                Capsule().fill(Color.accentColor.opacity(canAdjust ? 0.67 : 0.27))
                    .frame(width: upper, height: 5)
                    .offset(x: inset)
                if showsSailing {
                    Capsule().fill(.blue.opacity(canAdjust ? 0.9 : 0.35))
                        .frame(width: max(0, upper - lower), height: 5)
                        .offset(x: inset + lower)
                }
                if state.chargeControlMode == .native {
                    ForEach(limits, id: \.self) { tick in
                        Circle().fill(Color.primary.opacity(0.28))
                            .frame(width: 3, height: 3)
                            .offset(x: inset + width * fraction(tick) - 1.5)
                    }
                }
                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .strokeBorder(.primary.opacity(0.18))
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
                    .frame(width: thumbSize, height: thumbSize)
                    .opacity(canAdjust ? 1 : 0.55)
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
                    .simultaneously(with: DragGesture(minimumDistance: 3)
                        .onChanged { select(at: ($0.location.x - inset) / width) })
            )
        }
        .frame(height: 22)
        .focusable(canAdjust)
        .onMoveCommand { direction in
            switch direction {
            case .right, .up: step(increasing: true)
            case .left, .down: step(increasing: false)
            @unknown default: break
            }
        }
        .disabled(!canAdjust)
        .help(canRecharge ? strings.t("Double-click to charge once to the limit", "双击以单次充电至上限")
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
