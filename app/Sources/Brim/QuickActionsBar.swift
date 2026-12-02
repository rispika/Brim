import BrimCore
import SwiftUI

struct QuickActionsBar: View {
    let actions: PopoverActions
    let state: TelemetryState
    let strings: BrimL10n
    let focusCalibration: () -> Void

    private var store: BrimStore { actions.store }
    private var paused: Bool { state.chargeControlPaused }
    private var discharging: Bool { state.adapterEnabled == false }
    private var currentCharge: Int { state.currentCharge ?? store.snapshot?.power?.battery.systemChargePercent ?? 0 }
    private var pausedUntil: Date? { state.config?.disableUntil.flatMap(settingsDaemonDate) }
    private var canPause: Bool {
        state.capabilities.chargingControl && !actions.hasCalibration && !actions.isBusy
            && store.pendingLimit == nil && !actions.hasChargeOnce
            && (!paused && state.upperLimit < 100 || pausedUntil != nil)
    }

    var body: some View {
        VStack(spacing: 7) {
            buttons
            temporaryStatus
        }
    }

    private var buttons: some View {
        BrimGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                topUpControl
                dischargeControl
                calibrateOrPauseControl
            }
        }
    }

    private var topUpControl: some View {
        let active = actions.isToppingUpToFull
        return Menu {
            Button(strings.t("Charge to 100% Once", "单次充满至 100%")) {
                actions.toggleTopUp()
            }
            .monospacedDigit()
            .disabled(!actions.canStartTopUp)

            if state.chargeControlMode != .native {
                let targets = [85, 90, 95].filter { $0 > state.upperLimit }
                if !targets.isEmpty {
                    Divider()
                    ForEach(targets, id: \.self) { target in
                        Button(strings.t("Charge to \(target)% Once", "单次充电至 \(target)%")) {
                            actions.chargeOnce(to: target, strings: strings)
                        }
                        .monospacedDigit()
                        .disabled(!actions.canStartTopUp || target <= currentCharge)
                    }
                }
            }
        } label: {
            actionLabel(
                active ? strings.actions.stopTopUp : strings.t("Top Up", "充满"),
                symbol: active ? "arrow.up.circle.fill" : "arrow.up.circle"
            )
        } primaryAction: {
            actions.toggleTopUp()
        }
        .menuStyle(.button)
        .brimAdaptiveGlassButton(active: active, tint: .green)
        .controlSize(.regular)
        .focusEffectDisabled()
        .disabled(!actions.canToggleTopUp)
        .help(topUpHelp)
    }

    private var dischargeControl: some View {
        Button(action: actions.toggleDischarge) {
            actionLabel(
                strings.actions.discharge,
                symbol: discharging ? "arrow.down.circle.fill" : "arrow.down.circle"
            )
        }
        .brimAdaptiveGlassButton(active: discharging, tint: .orange)
        .controlSize(.regular)
        .focusEffectDisabled()
        .disabled(!actions.canToggleDischarge)
        .help(dischargeHelp)
        .accessibilityAddTraits(discharging ? .isSelected : [])
    }

    private var calibrateOrPauseControl: some View {
        let active = actions.hasCalibration || paused
        return Menu {
            if state.capabilities.calibration {
                Button(actions.hasCalibration ? strings.t("Show Calibration", "查看校准进度") : strings.t("Start Calibration", "开始电池校准")) {
                    calibrateOrPause()
                }
                .disabled(!actions.hasCalibration && (actions.isBusy || store.pendingLimit != nil || paused))
                Divider()
            }
            ForEach([1, 2, 4], id: \.self) { hours in
                Button(strings.t("Pause Limit \(hours)h", "暂停限充 \(hours) 小时")) {
                    pause(hours: hours)
                }
                .monospacedDigit()
                .disabled(!canPause)
            }
        } label: {
            actionLabel(
                calibrationTitle,
                symbol: actions.hasCalibration || state.capabilities.calibration ? "gauge.with.dots.needle.67percent" : "pause.circle"
            )
        } primaryAction: {
            calibrateOrPause()
        }
        .menuStyle(.button)
        .brimAdaptiveGlassButton(active: active, tint: .blue)
        .controlSize(.regular)
        .focusEffectDisabled()
        .disabled(!actions.hasCalibration && (state.capabilities.calibration
            ? actions.isBusy || store.pendingLimit != nil || paused
            : !canPause || paused))
        .help(calibrationHelp)
    }

    private func actionLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 20)
    }

    @ViewBuilder
    private var temporaryStatus: some View {
        if let pausedUntil, pausedUntil > .now {
            let end = pausedUntil.formatted(.dateTime.month(.abbreviated).day().hour().minute()
                .locale(strings.settingsLocale))
            statusRow(strings.t("Paused until \(end)", "暂停至 \(end)"), symbol: "pause.circle") {
                if let limit = state.config?.preDisableLimit, store.availableLimits.contains(limit) {
                    BrimChromeIconButton(symbol: "play", help: strings.t("Resume Charge Limit", "恢复充电上限"), size: 22) {
                        actions.clearFeedback()
                        store.scheduleLimit(limit)
                    }
                    .disabled(actions.isBusy || actions.hasCalibration || store.pendingLimit != nil)
                }
            }
        } else if let target = state.config?.chargeOnceTarget, (1..<100).contains(target) {
            statusRow(strings.t("One-time charge to \(target)%", "单次充电至 \(target)%"), symbol: "bolt") {
                BrimChromeIconButton(symbol: "xmark", help: strings.t("Cancel One-Time Charge", "取消单次充电"), size: 22) {
                    actions.cancelOneTimeCharge(strings: strings)
                }
                .disabled(actions.isBusy || actions.hasCalibration)
            }
        }
    }

    private func statusRow<Trailing: View>(
        _ title: String, symbol: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
            trailing()
        }
        .brimGlassCard(cornerRadius: 12, horizontalPadding: 10, verticalPadding: 5)
    }

    private var topUpHelp: String {
        if actions.hasCalibration {
            return strings.t("Top Up is unavailable during calibration", "校准期间无法使用充满功能")
        }
        return actions.isToppingUpToFull ? strings.t("Cancel charge to 100%", "取消充电至 100%")
            : strings.t("Charge to 100% once, or open menu for 85%/90%/95%.",
                        "单次充满至 100%，点击下拉可选择 85% / 90% / 95%。")
    }

    private var calibrationTitle: String {
        if actions.hasCalibration { return strings.t("Calibration", "校准") }
        return state.capabilities.calibration ? strings.t("Calibrate", "校准") : strings.t("Pause 2h", "暂停 2h")
    }

    private var calibrationHelp: String {
        if actions.hasCalibration { return strings.t("Show calibration progress", "显示校准进度") }
        return state.capabilities.calibration
            ? strings.t("Start calibration, or open menu for timed pause.", "开始校准，点击下拉可暂停限充 1/2/4 小时。")
            : strings.t("Pause charge control for 2 hours, or open menu for other durations.",
                        "暂停充电控制 2 小时，点击下拉可选择其他时长。")
    }

    private var dischargeHelp: String {
        if !state.capabilities.adapterControl {
            let mode = state.chargeControlMode.daemonLabel(strings: strings)
            return strings.t("Discharge is unavailable in \(mode) mode", "\(mode)模式下无法放电")
        }
        if actions.hasCalibration { return strings.t("Calibration is managing adapter power", "校准正在管理适配器供电") }
        if state.adapterEnabled == nil { return strings.t("Adapter state is unavailable", "无法获取适配器状态") }
        if !discharging, actions.hasChargeOnce {
            return strings.t("Discharge is unavailable during a one-time charge", "单次充电期间无法放电")
        }
        return discharging ? strings.t("Restore adapter power", "恢复适配器供电")
            : strings.t("Run on battery while plugged in", "连接电源时使用电池供电")
    }

    private func calibrateOrPause() {
        if actions.hasCalibration {
            focusCalibration()
            return
        }
        if state.capabilities.calibration {
            actions.clearFeedback()
            Task { await store.startCalibration() }
        } else {
            pause(hours: 2)
        }
    }

    private func pause(hours: Int) {
        guard canPause else { return }
        actions.pauseChargeLimit(hours: hours, strings: strings)
    }
}

// MARK: - AlDente Pro Quick Protection Switches in Popover

struct ProtectionQuickStrip: View {
    let actions: PopoverActions
    let state: TelemetryState
    let strings: BrimL10n

    private var store: BrimStore { actions.store }
    private var config: DaemonConfig? { state.config }
    private var sailingDelta: Int { config?.lowerLimitDelta ?? max(0, state.upperLimit - state.lowerLimit) }
    private var sailingSupported: Bool { state.capabilities.chargingControl && state.chargeControlMode != .native }
    private var sailingOn: Bool { sailingSupported && sailingDelta > 0 }
    private var heatOn: Bool { config?.heatProtectionEnabled == true }
    private var heatTriggered: Bool { state.heatProtectionActive == true || state.statusMode == .heatProtection }
    private var autoDischargeOn: Bool { config?.autoDischarge == true }
    private var sleepGuardOn: Bool { config?.disableChargingPreSleep == true }

    var body: some View {
        let items = availableItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(strings.t("Protections", "智能保护"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let threshold = config?.heatProtectionThresholdC, heatOn {
                        Text("\(strings.t("Heat", "温控")) \(Int(threshold.rounded()))°C")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(heatTriggered ? Color.red : .secondary)
                            .monospacedDigit()
                    }
                }

                BrimGlassGroup(spacing: 6) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: min(items.count, 4)),
                        spacing: 6
                    ) {
                        ForEach(items) { item in
                            Button(action: item.action) {
                                VStack(spacing: 3) {
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(item.title)
                                        .font(.system(size: 10, weight: .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .brimAdaptiveGlassButton(active: item.active, tint: item.tint)
                            .controlSize(.small)
                            .focusEffectDisabled()
                            .disabled(actions.isBusy)
                            .help(item.help)
                            .accessibilityAddTraits(item.active ? .isSelected : [])
                        }
                    }
                }
            }
            .brimGlassCard(horizontalPadding: 13, verticalPadding: 10)
        }
    }

    private struct QuickToggleItem: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let active: Bool
        let tint: Color
        let help: String
        let action: () -> Void
    }

    private var availableItems: [QuickToggleItem] {
        var result: [QuickToggleItem] = []

        if sailingSupported {
            result.append(QuickToggleItem(
                id: "sailing",
                title: strings.t("Sailing", "航行"),
                symbol: "wind",
                active: sailingOn,
                tint: .blue,
                help: sailingOn
                    ? strings.t("Sailing mode active (\(sailingDelta)% delta). Click to turn off.", "航行模式已开启（回差 \(sailingDelta)%），点击关闭。")
                    : strings.t("Enable Sailing mode (5% hysteresis) to avoid micro-charging cycles.", "开启航行模式（5% 回差），减少高频微充。"),
                action: {
                    actions.clearFeedback()
                    Task { await store.setLowerLimitDelta(sailingOn ? 0 : 5) }
                }
            ))
        }

        if state.capabilities.chargingControl {
            result.append(QuickToggleItem(
                id: "heat",
                title: strings.t("Heat", "温控"),
                symbol: heatTriggered ? "thermometer.high" : "thermometer.medium",
                active: heatOn,
                tint: heatTriggered ? .red : .orange,
                help: heatOn
                    ? strings.t("Heat Protection is enabled. Click to pause.", "高温保护已开启，点击关闭。")
                    : strings.t("Enable Heat Protection to pause charging when battery warms up.", "开启高温保护，电池过热时自动暂停充电。"),
                action: {
                    actions.clearFeedback()
                    Task { await store.setHeatProtection(enabled: !heatOn) }
                }
            ))
        }

        if state.capabilities.adapterControl {
            result.append(QuickToggleItem(
                id: "autodischarge",
                title: strings.t("Auto Dis.", "自动放电"),
                symbol: "arrow.down.to.line",
                active: autoDischargeOn,
                tint: .orange,
                help: autoDischargeOn
                    ? strings.t("Auto-Discharge is active when above charge limit.", "高于上限时自动切换电池放电已开启。")
                    : strings.t("Automatically discharge down to your charge limit when plugged in.", "接入电源且电量高于上限时自动放电至上限。"),
                action: {
                    actions.clearFeedback()
                    Task { await store.setAutoDischarge(enabled: !autoDischargeOn) }
                }
            ))
        }

        if state.capabilities.sleepHooks {
            result.append(QuickToggleItem(
                id: "sleep",
                title: strings.t("Sleep", "睡眠护电"),
                symbol: "moon.fill",
                active: sleepGuardOn,
                tint: .indigo,
                help: sleepGuardOn
                    ? strings.t("Stop Charging When Sleeping is enabled.", "睡眠前暂停充电已开启。")
                    : strings.t("Pause charging automatically when your Mac goes to sleep.", "合盖或休眠时自动停止充电。"),
                action: {
                    actions.clearFeedback()
                    Task { await store.setDisableChargingPreSleep(!sleepGuardOn) }
                }
            ))
        }

        return result
    }
}
