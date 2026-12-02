import AppKit
import BrimCore
import SwiftUI

struct ChargeLimitSliderView: View {
    let actions: PopoverActions
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n
    var embedded: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDragging = false

    private var store: BrimStore { actions.store }
    private var limits: [Int] { store.availableLimits }
    private var limit: Int { store.pendingLimit ?? state.upperLimit }
    private var sailingDelta: Int { max(0, state.upperLimit - state.lowerLimit) }
    private var showsSailing: Bool { sailingDelta > 0 && state.chargeControlMode != .native }
    private var canAdjust: Bool { disabledReason == nil && !actions.isBusy }
    private var currentCharge: Int? { state.currentCharge ?? battery?.systemChargePercent }

    private var disabledReason: String? {
        if actions.hasCalibration { return strings.t("Calibration is managing the charge limit.", "校准正在管理充电上限。") }
        if !state.capabilities.chargingControl { return strings.t("Charge control is unavailable on this Mac.", "此 Mac 不支持充电控制。") }
        if state.chargeControlPaused { return strings.t("Charge control is temporarily paused.", "充电控制已临时暂停。") }
        if limits.count < 2 { return strings.t("No adjustable limits in this mode.", "当前模式下没有可调上限。") }
        return nil
    }

    private var canRecharge: Bool {
        guard canAdjust, store.canQuickTopUp, !actions.isToppingUpToFull,
              let charge = currentCharge else { return false }
        return charge < state.upperLimit
    }

    var body: some View {
        if embedded {
            content
        } else {
            content
                .brimGlassCard(horizontalPadding: 14, verticalPadding: 11)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(strings.dashboard.chargeLimit)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if showsSailing {
                    Text("\(max(0, limit - sailingDelta))–\(limit)%")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.85))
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
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(canAdjust ? .primary : .secondary)
                    .monospacedDigit()
            }

            controlCenterSlider

            if let disabledReason {
                Text(disabledReason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else if showsSailing {
                Text(strings.t("Double-click slider to charge once to \(limit)%", "双击滑条可立即单次回充至 \(limit)%"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // Authentic Apple macOS Control Center full-capsule neutral glass slider.
    private var controlCenterSlider: some View {
        GeometryReader { geometry in
            let height: CGFloat = 22
            let width = max(height, geometry.size.width)
            let travel = max(1, width - height)
            let upperFraction = fraction(limit)
            let fillWidth = height + travel * upperFraction
            let lowerCenter = height / 2 + travel * fraction(limit - sailingDelta)
            let upperCenter = height / 2 + travel * upperFraction

            ZStack(alignment: .leading) {
                // Recessed neutral glass trough
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08))
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                                lineWidth: 0.5
                            )
                    }

                // Pure luminous white Control Center fill
                Capsule()
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(canAdjust ? 0.90 : 0.36)
                            : Color.white.opacity(canAdjust ? 0.96 : 0.55)
                    )
                    .shadow(
                        color: colorScheme == .light ? Color.black.opacity(0.12) : Color.clear,
                        radius: 2,
                        y: 0.5
                    )
                    .frame(width: fillWidth, height: height)

                // Subtle sailing range band inside the filled capsule
                if showsSailing, upperCenter > lowerCenter + 2 {
                    Capsule()
                        .fill(Color.blue.opacity(canAdjust ? 0.24 : 0.12))
                        .frame(width: max(6, upperCenter - lowerCenter), height: height - 4)
                        .offset(x: lowerCenter)
                        .allowsHitTesting(false)
                }

                // Discrete hardware notches only when there are <= 12 steps
                if limits.count <= 12 {
                    ForEach(limits, id: \.self) { tick in
                        let tickX = height / 2 + travel * fraction(tick)
                        let insideFill = tickX <= fillWidth - 4
                        Circle()
                            .fill(insideFill ? Color.black.opacity(0.22) : Color.primary.opacity(0.26))
                            .frame(width: 2.5, height: 2.5)
                            .offset(x: tickX - 1.25)
                            .allowsHitTesting(false)
                    }
                }

                // Subtle live battery level marker when current charge differs from limit
                if let charge = currentCharge,
                   let minLimit = limits.first,
                   let maxLimit = limits.last,
                   charge >= minLimit, charge <= maxLimit, abs(charge - limit) >= 3
                {
                    let chargeX = height / 2 + travel * fraction(charge)
                    let insideFill = chargeX <= fillWidth - 2
                    Capsule()
                        .fill(insideFill ? Color.black.opacity(0.35) : Color.primary.opacity(0.45))
                        .frame(width: 2, height: 10)
                        .offset(x: chargeX - 1)
                        .allowsHitTesting(false)
                }

                // Leading monochrome glyph inside the white fill (matches Control Center brightness/volume)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(canAdjust ? 0.52 : 0.30))
                    .frame(width: height, height: height)
                    .allowsHitTesting(false)

                // Tactile circular end cap
                Circle()
                    .fill(Color.white)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5)
                    }
                    .shadow(color: Color.black.opacity(isDragging ? 0.24 : 0.14), radius: isDragging ? 3 : 1.5, y: 0.5)
                    .frame(width: height - 2, height: height - 2)
                    .scaleEffect(isDragging ? 1.04 : 1.0)
                    .animation(.easeOut(duration: 0.12), value: isDragging)
                    .offset(x: fillWidth - height + 1)
                    .opacity(canAdjust ? 1 : 0.55)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height, alignment: .leading)
            .contentShape(Capsule())
            .gesture(
                SpatialTapGesture(count: 2)
                    .exclusively(before: SpatialTapGesture())
                    .onEnded { result in
                        switch result {
                        case .first: recharge()
                        case .second(let tap): select(at: (tap.location.x - height / 2) / travel)
                        }
                    }
                    .simultaneously(
                        with: DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                isDragging = true
                                select(at: (value.location.x - height / 2) / travel)
                            }
                            .onEnded { _ in
                                isDragging = false
                            }
                    )
            )
        }
        .frame(height: 22)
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
