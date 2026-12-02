import AppKit
import BrimCore
import SwiftUI

struct ChargeLimitSliderView: View {
    let actions: PopoverActions
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragDraft: Double?

    private var store: BrimStore { actions.store }
    private var limits: [Int] { store.availableLimits }
    private var limit: Int { store.pendingLimit ?? state.upperLimit }
    private var displayedLimit: Int { dragDraft.map { snap(Int($0.rounded())) } ?? limit }
    private var sailingDelta: Int { max(0, state.upperLimit - state.lowerLimit) }
    private var showsSailing: Bool { sailingDelta > 0 && state.chargeControlMode != .native }
    private var canAdjust: Bool { disabledReason == nil && !actions.isBusy }
    private var currentCharge: Int? { state.currentCharge ?? battery?.systemChargePercent }

    private var presetOptions: [Int] {
        let candidates = [60, 80, 90, 100]
        return candidates.filter { limits.contains($0) }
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
              let charge = currentCharge else { return false }
        return charge < state.upperLimit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(showsSailing
                    ? "\(max(0, displayedLimit - sailingDelta))–\(displayedLimit)%"
                    : strings.t("Limit", "上限"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()

                nativeSlider

                if canRecharge {
                    let title = strings.t("Charge once to \(limit)%", "单次充电至 \(limit)%")
                    Button {
                        recharge()
                    } label: {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .controlSize(.mini)
                    .brimAdaptiveGlassButton(active: false)
                    .focusEffectDisabled()
                    .help(title)
                    .accessibilityLabel(title)
                }
                if store.pendingLimit != nil {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .help(strings.t("Applying charge limit", "正在应用充电上限"))
                        .accessibilityLabel(strings.t("Applying charge limit", "正在应用充电上限"))
                }
                Text("\(displayedLimit)%")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(canAdjust ? .primary : .secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : BrimMotion.numeric, value: displayedLimit)
                    .fixedSize()
                    .frame(minWidth: 36, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .help(disabledReason ?? "")

            if presetOptions.count >= 2 && disabledReason == nil {
                presetPicker
            }
        }
    }

    private var nativeSlider: some View {
        let minVal = Double(limits.first ?? 20)
        let maxVal = Double(limits.last ?? 100)
        let safeMax = max(minVal + 1, maxVal)
        let binding = Binding<Double>(
            get: { min(max(dragDraft ?? Double(limit), minVal), safeMax) },
            set: { newValue in
                let snapped = snap(Int(newValue.rounded()))
                if dragDraft != nil {
                    if snap(Int((dragDraft ?? newValue).rounded())) != snapped {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    dragDraft = newValue
                } else {
                    apply(snapped)
                }
            }
        )

        return Slider(
            value: binding,
            in: minVal...safeMax,
            step: 1
        ) {
            Text(strings.dashboard.chargeLimit)
        } onEditingChanged: { editing in
            if editing {
                dragDraft = Double(limit)
            } else if let draft = dragDraft {
                dragDraft = nil
                apply(snap(Int(draft.rounded())))
            }
        }
        .labelsHidden()
        .controlSize(.regular)
        .disabled(!canAdjust)
        .accessibilityLabel(strings.dashboard.chargeLimit)
        .accessibilityValue(strings.t("\(displayedLimit) percent", "\(displayedLimit)%"))
        .accessibilityHint(disabledReason ?? "")
        .accessibilityAction(named: Text(strings.t("Charge once to limit", "单次充电至上限")), recharge)
    }

    private var presetPicker: some View {
        let selection = Binding<Int?>(
            get: { presetOptions.contains(displayedLimit) ? displayedLimit : nil },
            set: { newValue in
                if let newValue { apply(newValue) }
            }
        )

        return Picker(strings.t("Charge Presets", "充电预设"), selection: selection) {
            ForEach(presetOptions, id: \.self) { preset in
                Text("\(preset)%")
                    .monospacedDigit()
                    .tag(Optional(preset))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .disabled(!canAdjust)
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

    private func recharge() {
        guard canRecharge else { return }
        actions.clearFeedback()
        store.chargeOnceToLimit()
    }
}
