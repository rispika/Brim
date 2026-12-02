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
        HStack(spacing: 8) {
            actionButton(
                actions.isToppingUpToFull ? strings.actions.stopTopUp : strings.t("Top Up", "充满"),
                symbol: actions.isToppingUpToFull ? "arrow.up.circle.fill" : "arrow.up.circle",
                active: actions.isToppingUpToFull,
                tint: Color(red: 0.20, green: 0.84, blue: 0.64),
                help: topUpHelp,
                action: actions.toggleTopUp
            )
            .disabled(!actions.canToggleTopUp)
            .contextMenu {
                Button(strings.t("Charge to 100% Once", "单次充电至 100%")) {
                    actions.toggleTopUp()
                }
                .monospacedDigit()
                .disabled(!actions.canStartTopUp)

                if state.chargeControlMode != .native {
                    ForEach([85, 90, 95].filter { $0 > state.upperLimit }, id: \.self) { target in
                        Button(strings.t("Charge to \(target)% Once", "单次充电至 \(target)%")) {
                            actions.chargeOnce(to: target, strings: strings)
                        }
                        .monospacedDigit()
                        .disabled(!actions.canStartTopUp || target <= currentCharge)
                    }
                }
            }

            actionButton(
                strings.actions.discharge,
                symbol: discharging ? "arrow.down.circle.fill" : "arrow.down.circle",
                active: discharging,
                tint: .orange,
                help: dischargeHelp,
                action: actions.toggleDischarge
            )
            .disabled(!actions.canToggleDischarge)

            actionButton(
                calibrationTitle,
                symbol: actions.hasCalibration || state.capabilities.calibration ? "gauge.with.dots.needle.67percent" : "pause.circle",
                active: actions.hasCalibration || paused,
                tint: .indigo,
                help: calibrationHelp,
                action: calibrateOrPause
            )
            .disabled(!actions.hasCalibration && (state.capabilities.calibration
                ? actions.isBusy || store.pendingLimit != nil || paused
                : !canPause || paused))
            .contextMenu {
                ForEach([1, 2, 4], id: \.self) { hours in
                    Button(strings.t("Pause \(hours)h", "暂停 \(hours) 小时")) { pause(hours: hours) }
                        .monospacedDigit()
                        .disabled(!canPause)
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
        .brimGlassCard(cornerRadius: 10, horizontalPadding: 10, verticalPadding: 4)
    }

    private var topUpHelp: String {
        if actions.hasCalibration {
            return strings.t("Top Up is unavailable during calibration", "校准期间无法使用充满功能")
        }
        return actions.isToppingUpToFull ? strings.t("Cancel charge to 100%", "取消充电至 100%")
            : strings.t("Charge to 100% once. Control-click for more targets.",
                        "单次充满至 100%。按住 Control 键点按可选择其他目标。")
    }

    private var calibrationTitle: String {
        if actions.hasCalibration { return strings.t("Calibration", "校准") }
        return state.capabilities.calibration ? strings.t("Calibrate", "校准") : strings.t("Pause 2h", "暂停 2h")
    }

    private var calibrationHelp: String {
        if actions.hasCalibration { return strings.t("Show calibration progress", "显示校准进度") }
        return state.capabilities.calibration
            ? strings.t("Start calibration. Control-click for pause options.", "开始校准。按住 Control 键点按可选择暂停时长。")
            : strings.t("Pause charge control for 2 hours. Control-click for other durations.",
                        "暂停充电控制 2 小时。按住 Control 键点按可选择其他时长。")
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

    private func actionButton(
        _ title: String,
        symbol: String,
        active: Bool,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuickActionGlassStyle(active: active, tint: tint))
        .focusEffectDisabled()
        .help(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct QuickActionGlassStyle: ButtonStyle {
    let active: Bool
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: BrimGlass.controlCornerRadius, style: .continuous)
        configuration.label
            .foregroundStyle(active ? tint : .primary)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if active {
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    } else {
                        shape.fill(BrimGlass.surfaceWash(for: colorScheme))
                    }
                    if isEnabled && (configuration.isPressed || hovered) {
                        shape.fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.05))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    active
                        ? tint.opacity(0.40)
                        : (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.09)),
                    lineWidth: 0.6
                )
            }
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.42)
            .onHover { hovered = $0 }
    }
}
