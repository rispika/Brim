import AppKit
import BrimCore
import SwiftUI

struct ChargeLimitSliderView: View {
    let actions: PopoverActions
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n
    var embedded: Bool = false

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
        if embedded {
            content
        } else {
            content
                .brimGlassCard(horizontalPadding: 14, verticalPadding: 11)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(strings.dashboard.chargeLimit)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if showsSailing {
                    Text("\(max(0, displayedLimit - sailingDelta))–\(displayedLimit)%")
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
                if canRecharge {
                    Button {
                        recharge()
                    } label: {
                        Label(strings.t("Charge Now", "立即回充"), systemImage: "bolt.fill")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .controlSize(.mini)
                    .brimAdaptiveGlassButton(active: false)
                    .focusEffectDisabled()
                    .help(strings.t("Charge once to \(limit)%", "单次充电至 \(limit)%"))
                }
                Text("\(displayedLimit)%")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(canAdjust ? .primary : .secondary)
                    .monospacedDigit()
            }

            nativeSlider

            // Official macOS Segmented Picker for instant AlDente-style limit presets with Liquid Glass droplet lens.
            if presetOptions.count >= 2 && disabledReason == nil {
                presetPicker
            }

            if let disabledReason {
                Text(disabledReason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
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
                Text(presetTitle(preset))
                    .monospacedDigit()
                    .tag(Optional(preset))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .disabled(!canAdjust)
    }

    private func presetTitle(_ preset: Int) -> String {
        switch preset {
        case 60: strings.t("60% Eco", "60% 长寿")
        case 80: strings.t("80% Desk", "80% 均衡")
        case 90: strings.t("90%", "90%")
        case 100: strings.t("100%", "100%")
        default: "\(preset)%"
        }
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
