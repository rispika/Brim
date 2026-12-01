import BrimCore
import SwiftUI

struct QuickActionsBar: View {
    let actions: PopoverActions
    let state: TelemetryState
    let focusCalibration: () -> Void

    private var store: BrimStore { actions.store }
    private var paused: Bool { state.chargeControlPaused }
    private var discharging: Bool { state.adapterEnabled == false }

    var body: some View {
        HStack(spacing: 6) {
            actionButton(
                actions.isToppingUpToFull ? "Cancel Top Up" : "Top Up",
                symbol: actions.isToppingUpToFull ? "arrow.up.circle.fill" : "arrow.up.circle",
                active: actions.isToppingUpToFull,
                help: actions.hasCalibration ? "Top Up is unavailable during calibration"
                    : actions.isToppingUpToFull ? "Cancel charge to 100%" : "Charge to 100%",
                action: actions.toggleTopUp
            )
            .disabled(!actions.canToggleTopUp)

            actionButton(
                "Discharge", symbol: discharging ? "arrow.down.circle.fill" : "arrow.down.circle",
                active: discharging, help: dischargeHelp, action: actions.toggleDischarge
            )
            .disabled(!actions.canToggleDischarge)

            actionButton(
                actions.hasCalibration ? "Calibration" : state.capabilities.calibration ? "Calibrate" : "Pause",
                symbol: actions.hasCalibration || state.capabilities.calibration ? "gauge.with.dots.needle.67percent" : "pause.circle",
                active: actions.hasCalibration || paused,
                help: actions.hasCalibration ? "Show calibration progress"
                    : state.capabilities.calibration ? "Start battery calibration" : "Pause charge control for 2 hours",
                action: calibrateOrPause
            )
            .disabled(!actions.hasCalibration && (actions.isBusy || store.pendingLimit != nil || paused
                || !(state.capabilities.calibration || state.capabilities.chargingControl)))
        }
    }

    private var dischargeHelp: String {
        if !state.capabilities.adapterControl { return "Discharge is unavailable in \(state.chargeControlMode.title) mode" }
        if actions.hasCalibration { return "Calibration is managing adapter power" }
        if state.adapterEnabled == nil { return "Adapter state is unavailable" }
        if !discharging, actions.hasChargeOnce { return "Discharge is unavailable during a one-time charge" }
        return discharging ? "Restore adapter power" : "Run on battery while plugged in"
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
