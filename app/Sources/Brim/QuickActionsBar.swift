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

    var body: some View {
        HStack(spacing: 6) {
            actionButton(
                actions.isToppingUpToFull ? strings.actions.stopTopUp : strings.t("Top Up", "充满"),
                symbol: actions.isToppingUpToFull ? "arrow.up.circle.fill" : "arrow.up.circle",
                active: actions.isToppingUpToFull,
                help: topUpHelp,
                action: actions.toggleTopUp
            )
            .disabled(!actions.canToggleTopUp)

            actionButton(
                strings.actions.discharge, symbol: discharging ? "arrow.down.circle.fill" : "arrow.down.circle",
                active: discharging, help: dischargeHelp, action: actions.toggleDischarge
            )
            .disabled(!actions.canToggleDischarge)

            actionButton(
                calibrationTitle,
                symbol: actions.hasCalibration || state.capabilities.calibration ? "gauge.with.dots.needle.67percent" : "pause.circle",
                active: actions.hasCalibration || paused,
                help: calibrationHelp,
                action: calibrateOrPause
            )
            .disabled(!actions.hasCalibration && (actions.isBusy || store.pendingLimit != nil || paused
                || !(state.capabilities.calibration || state.capabilities.chargingControl)))
        }
    }

    private var topUpHelp: String {
        if actions.hasCalibration {
            return strings.t("Top Up is unavailable during calibration", "校准期间无法使用充满功能")
        }
        return actions.isToppingUpToFull ? strings.t("Cancel charge to 100%", "取消充电至 100%")
            : strings.t("Charge to 100%", "充电至 100%")
    }

    private var calibrationTitle: String {
        if actions.hasCalibration { return strings.t("Calibration", "校准") }
        return state.capabilities.calibration ? strings.t("Calibrate", "校准") : strings.t("Pause", "暂停")
    }

    private var calibrationHelp: String {
        if actions.hasCalibration { return strings.t("Show calibration progress", "显示校准进度") }
        return state.capabilities.calibration ? strings.actions.startCalibration
            : strings.t("Pause charge control for 2 hours", "暂停充电控制 2 小时")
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
        actions.clearFeedback()
        Task {
            if state.capabilities.calibration {
                await store.startCalibration()
            } else {
                await store.disable(for: "2h")
            }
        }
    }

    private func actionButton(
        _ title: String, symbol: String, active: Bool, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 39)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuickActionStyle(active: active))
        .help(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct QuickActionStyle: ButtonStyle {
    let active: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        configuration.label
            .foregroundStyle(active ? Color.accentColor : .primary)
            .background(active ? Color.accentColor.opacity(0.12) : .primary.opacity(0.035), in: shape)
            .background(.primary.opacity(isEnabled && configuration.isPressed ? 0.11 : isEnabled && hovered ? 0.055 : 0), in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}
