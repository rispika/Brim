import BrimCore
import SwiftUI
import Testing
@testable import Brim

struct CalibrationProgressCardTests {
    @MainActor
    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func expandedCardFitsIdenticallyForEveryHoveredStep(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let actions = PopoverActions(store: BrimStore())
        let panelState = PanelState()
        let power = try JSONDecoder().decode(PowerTelemetry.self, from: Data("""
        {
            "Adapter": {"InputVoltage": 0, "InputAmperage": 0},
            "Battery": {"CycleCount": 42},
            "Calculations": {"ACPower": 0, "BatteryPower": -14.2, "SystemPower": 14.2, "HealthByMaxCapacity": 96}
        }
        """.utf8))

        let runningPhases = try CalibrationStep.allCases.map { try status(phase: $0.rawValue) }
        let paused = try status(phase: CalibrationStep.discharge.rawValue, pluggedIn: false, paused: true)
        let failed = try status(phase: "Error", message: strings.t(
            "The adapter could not be re-enabled during calibration. Reconnect it before restoring the original settings.",
            "校准期间无法重新启用电源适配器。请重新连接适配器，然后恢复原设置。"
        ))

        // Measure both the requested width and the width inside the popover's 11pt side insets.
        for width in [BrimGlass.panelWidth, BrimGlass.panelWidth - 22] {
            for calibration in runningPhases + [paused, failed] {
                let card = CalibrationProgressCard(
                    calibration: calibration, state: nil, power: power, actions: actions,
                    panelState: panelState, strings: strings, isExpanded: .constant(true)
                )
                let proposed = CGSize(width: width, height: .greatestFiniteMagnitude)
                let hosting = NSHostingController(rootView: card.cardContent(
                    remaining: calibration.remainingHoldSeconds, hoveredStep: nil
                ))
                let live = hosting.sizeThatFits(in: proposed)
                #expect(abs(live.width - width) < 0.001)
                #expect(live.height.isFinite && live.height > 0)

                for step in CalibrationStep.allCases {
                    hosting.rootView = card.cardContent(
                        remaining: calibration.remainingHoldSeconds, hoveredStep: step
                    )
                    let hovered = hosting.sizeThatFits(in: proposed)
                    #expect(hovered == live, "\(calibration.phase), \(step), proposed width \(width)")
                }
            }
        }
    }

    private func status(phase: String, pluggedIn: Bool = true, paused: Bool = false, message: String = "") throws -> CalibrationStatus {
        let data = try JSONSerialization.data(withJSONObject: [
            "phase": phase,
            "chargePercent": phase == CalibrationStep.hold.rawValue ? 100 : 92,
            "pluggedIn": pluggedIn,
            "remainingHoldSeconds": 5400,
            "startedAt": "2026-11-22T10:00:00Z",
            "paused": paused,
            "canPause": true,
            "canCancel": true,
            "message": message,
            "dischargeThreshold": 18,
            "holdDurationMinutes": 120,
            "restoreLimit": 80,
            "scheduledAt": "0001-01-01T00:00:00Z",
        ])
        return try JSONDecoder().decode(CalibrationStatus.self, from: data)
    }
}
