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
    private var calibrationTargets: CalibrationTargets { CalibrationTargets(state: state) }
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
        BrimGlassGroup(spacing: 7) {
            HStack(spacing: 7) {
                QuickActionTile(
                    title: actions.isToppingUpToFull ? strings.actions.stopTopUp : strings.t("Top Up", "充满"),
                    symbol: actions.isToppingUpToFull ? "arrow.up.circle.fill" : "arrow.up.circle",
                    active: actions.isToppingUpToFull,
                    tint: .green,
                    disabled: !actions.canToggleTopUp,
                    help: topUpHelp,
                    primaryAction: actions.toggleTopUp
                ) {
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
                }

                QuickActionTile(
                    title: strings.actions.discharge,
                    symbol: discharging ? "arrow.down.circle.fill" : "arrow.down.circle",
                    active: discharging,
                    tint: .orange,
                    disabled: !actions.canToggleDischarge,
                    help: dischargeHelp,
                    primaryAction: actions.toggleDischarge
                )

                QuickActionTile(
                    title: calibrationTitle,
                    symbol: actions.hasCalibration || state.capabilities.calibration ? "gauge.with.dots.needle.67percent" : "pause.circle",
                    active: actions.hasCalibration || paused,
                    tint: .blue,
                    disabled: !actions.hasCalibration && (state.capabilities.calibration
                        ? actions.isBusy || store.pendingLimit != nil || paused
                        : !canPause || paused),
                    help: calibrationHelp,
                    primaryAction: calibrateOrPause
                ) {
                    if state.capabilities.calibration {
                        Button(actions.hasCalibration ? strings.t("Show Calibration", "查看校准进度") : strings.t("Start Calibration", "开始电池校准")) {
                            calibrateOrPause()
                        }
                        .disabled(!actions.hasCalibration && (actions.isBusy || store.pendingLimit != nil || paused))
                        if !actions.hasCalibration {
                            let sequence = calibrationTargets.sequence(strings)
                            Button(strings.t("Cycle: \(sequence)", "流程：\(sequence)")) {}
                                .disabled(true)
                        }
                        Divider()
                    }
                    ForEach([1, 2, 4], id: \.self) { hours in
                        Button(strings.t("Pause Limit \(hours)h", "暂停限充 \(hours) 小时")) {
                            pause(hours: hours)
                        }
                        .monospacedDigit()
                        .disabled(!canPause)
                    }
                }
            }
        }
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
        guard state.capabilities.calibration else {
            return strings.t("Pause charge control for 2 hours, or open menu for other durations.",
                             "暂停充电控制 2 小时，点击下拉可选择其他时长。")
        }
        let targets = calibrationTargets
        return strings.t(
            "Start calibration: discharge to \(targets.threshold)%, charge to 100%, hold for \(targets.holdMinutes) min, then return to \(targets.restoreLimit)% and restore your settings. Open the menu to pause the limit for 1, 2, or 4 hours.",
            "开始电池校准：放电至 \(targets.threshold)% → 充满至 100% → 保持 \(targets.holdMinutes) 分钟 → 回落至 \(targets.restoreLimit)% 并恢复原设置。点击下拉可暂停限充 1/2/4 小时。"
        )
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

/// Uniform frosted-glass quick action tile so plain buttons and split-menu buttons share identical height,
/// radius, fill, and border across macOS 14–27.
private struct QuickActionTile<MenuContent: View>: View {
    let title: String
    let symbol: String
    let active: Bool
    let tint: Color
    let disabled: Bool
    let help: String
    let primaryAction: () -> Void
    let hasMenu: Bool
    @ViewBuilder let menuContent: () -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    init(
        title: String,
        symbol: String,
        active: Bool,
        tint: Color,
        disabled: Bool,
        help: String,
        primaryAction: @escaping () -> Void,
        @ViewBuilder menuContent: @escaping () -> MenuContent
    ) {
        self.title = title
        self.symbol = symbol
        self.active = active
        self.tint = tint
        self.disabled = disabled
        self.help = help
        self.primaryAction = primaryAction
        self.hasMenu = true
        self.menuContent = menuContent
    }

    var body: some View {
        let cornerRadius: CGFloat = 11
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let tile = HStack(spacing: 0) {
            Button(action: primaryAction) {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, hasMenu ? 6 : 8)
                .padding(.trailing, hasMenu ? 3 : 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(disabled)

            if hasMenu {
                Rectangle()
                    .fill(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.12))
                    .frame(width: 0.6, height: 14)

                Menu {
                    menuContent()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .frame(width: 22, height: 30)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .focusEffectDisabled()
                .disabled(disabled)
            }
        }
        .foregroundStyle(active ? Color.white : .primary)
        .frame(maxWidth: .infinity)
        .frame(height: 30)

        Group {
            if #available(macOS 26.0, *) {
                tile
                    .glassEffect(
                        active ? .regular.tint(tint.opacity(0.84)).interactive(!disabled)
                               : .regular.interactive(!disabled),
                        in: .rect(cornerRadius: cornerRadius)
                    )
            } else {
                tile
                    .background {
                        ZStack {
                            if active {
                                shape.fill(tint.opacity(0.88))
                            } else {
                                shape.fill(BrimGlass.neutralFill(for: colorScheme, elevated: true))
                            }
                            if !disabled && hovered {
                                shape.fill(Color.primary.opacity(0.06))
                            }
                        }
                    }
                    .overlay {
                        if !active {
                            shape.strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .onHover { hovered = $0 }
            }
        }
        .contentShape(shape)
        .opacity(disabled ? 0.42 : 1)
        .help(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private extension QuickActionTile where MenuContent == EmptyView {
    init(
        title: String,
        symbol: String,
        active: Bool,
        tint: Color,
        disabled: Bool,
        help: String,
        primaryAction: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.active = active
        self.tint = tint
        self.disabled = disabled
        self.help = help
        self.primaryAction = primaryAction
        self.hasMenu = false
        self.menuContent = { EmptyView() }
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
    private var heatHelp: String {
        guard heatOn else {
            return strings.t("Enable Heat Protection to pause charging when battery warms up.",
                             "开启高温保护，电池过热时自动暂停充电。")
        }
        if let threshold = config?.heatProtectionThresholdC {
            let limit = threshold.formatted(.number.precision(.fractionLength(0...1)))
            return strings.t("Heat Protection is enabled at \(limit)°C. Click to turn off.",
                             "高温保护已开启，阈值为 \(limit)°C，点击关闭。")
        }
        return strings.t("Heat Protection is enabled. Click to turn off.", "高温保护已开启，点击关闭。")
    }
    private var autoDischargeOn: Bool { config?.autoDischarge == true }
    private var sleepGuardOn: Bool { config?.disableChargingPreSleep == true }

    var body: some View {
        let items = availableItems
        if !items.isEmpty {
            BrimGlassGroup(spacing: 5) {
                HStack(spacing: 5) {
                    ForEach(items) { item in
                        Button(action: item.action) {
                            HStack(spacing: 3) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .accessibilityHidden(true)
                                Text(item.title)
                                    .font(.system(size: 10, weight: .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity, minHeight: 18)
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
            .brimGlassCard(horizontalPadding: 10, verticalPadding: 7)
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
                help: heatHelp,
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
                title: strings.t("Sleep", "睡眠"),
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
