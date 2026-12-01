import BrimCore
import SwiftUI

struct CalibrationSettingsView: View {
    let store: BrimStore
    let preferences: AppPreferences

    @State private var holdStatusReceivedAt = Date.now

    private var strings: BrimL10n { preferences.strings }
    private var state: TelemetryState? { store.snapshot?.state }
    private var status: CalibrationStatus? { store.snapshot?.calibration }
    private var threshold: Int { state?.config?.calibrationDischargeThreshold ?? 15 }
    private var holdMinutes: Int { state?.config?.calibrationHoldDurationMinutes ?? 120 }
    private var busy: Bool { store.isPerformingAction }
    private var issue: String? {
        store.settingsConnectionIssue(strings) ?? (state?.capabilities.calibration == true ? nil : strings.t(
            "Calibration requires independent adapter control on this Mac.",
            "此 Mac 需支持独立的适配器供电控制才能校准。"
        ))
    }

    var body: some View {
        Form {
            statusSection
            parameterSection
            guideSection

            if let error = store.actionError {
                SettingsActionError(summary: strings.errors.actionFailed, detail: error)
            }
        }
        .formStyle(.grouped)
        .onChange(of: state?.updatedAt, initial: true) { holdStatusReceivedAt = .now }
        .onChange(of: status?.remainingHoldSeconds) { holdStatusReceivedAt = .now }
        .onChange(of: status?.paused) { holdStatusReceivedAt = .now }
    }

    private var statusSection: some View {
        Section(strings.t("Calibration Status", "校准状态")) {
            if let status, status.phase != "Idle" {
                LabeledContent(strings.t("Current Phase", "当前阶段")) {
                    HStack(spacing: 8) {
                        if status.paused {
                            SettingsBadge(title: strings.t("Paused", "已暂停"), tint: .orange)
                        }
                        Text(phaseTitle(status.phase))
                    }
                }
                if let completed = completedStages(for: status.phase) {
                    ProgressView(value: completed, total: 4)
                        .accessibilityLabel(strings.t("Calibration Progress", "校准进度"))
                    LabeledContent(strings.dashboard.currentCharge, value: "\(status.chargePercent)%")
                    if status.phase == "HoldAfterFull" {
                        holdCountdown(status)
                    }
                }
                if !status.message.isEmpty {
                    SettingsActionError(summary: strings.t(status.message, "校准报告了错误。"),
                                        detail: status.message)
                }
                calibrationControls(status)
            } else {
                SettingsNote(text: issue ?? strings.t("No calibration is running.", "当前未在进行校准。"),
                             symbol: issue == nil ? nil : "info.circle")
                startButton
            }
            if let issue, let status, status.phase != "Idle" {
                SettingsNote(text: issue, symbol: "info.circle")
            }
        }
    }

    private func holdCountdown(_ status: CalibrationStatus) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = status.paused ? 0 : Int(max(0, context.date.timeIntervalSince(holdStatusReceivedAt)))
            let remaining = max(0, status.remainingHoldSeconds - elapsed)
            LabeledContent(strings.t("Hold Time Remaining", "剩余保持时间"),
                           value: Duration.seconds(remaining).formatted(.time(pattern: .hourMinuteSecond)))
                .monospacedDigit()
        }
    }

    private func calibrationControls(_ status: CalibrationStatus) -> some View {
        HStack(spacing: 8) {
            if status.phase == "Error" {
                startButton
            } else {
                Button(status.paused ? strings.t("Resume", "继续") : strings.t("Pause", "暂停")) {
                    Task {
                        if status.paused {
                            await store.resumeCalibration()
                        } else {
                            await store.pauseCalibration()
                        }
                    }
                }
                .disabled(!status.canPause)
            }
            Button(strings.actions.cancel) {
                Task { await store.cancelCalibration() }
            }
            .disabled(!status.canCancel)
        }
        .disabled(store.connection != .connected || busy)
    }

    private var startButton: some View {
        Button(strings.t("Start Calibration Now", "立即开始校准")) {
            Task { await store.startCalibration() }
        }
        .buttonStyle(.borderedProminent)
        .settingsGate(issue, busy: busy)
    }

    private var parameterSection: some View {
        Section(strings.t("Calibration Parameters", "校准参数")) {
            SettingsSlider(title: strings.t("Discharge Threshold", "放电阈值"),
                           value: Double(threshold), bounds: 10...30,
                           display: { "\(Int($0))%" }) { value in
                Task { await store.setCalibrationDischargeThreshold(Int(value)) }
            }
            .settingsGate(issue, busy: busy)

            Stepper(value: Binding(
                get: { min(max(holdMinutes, 15), 240) },
                set: { minutes in Task { await store.setCalibrationHoldDuration(minutes) } }
            ), in: 15...240) {
                LabeledContent(strings.t("Full-Charge Hold Duration", "满电保持时长"),
                               value: strings.t("\(holdMinutes) min", "\(holdMinutes) 分钟"))
            }
            .settingsGate(issue, busy: busy)

            SettingsNote(text: issue ?? strings.t("Changes apply to the next calibration.",
                                                  "更改将在下次校准时生效。"),
                         symbol: issue == nil ? nil : "info.circle")
        }
    }

    private var guideSection: some View {
        Section(strings.t("What to Expect", "校准流程")) {
            SettingsNote(text: strings.t("Keep the power adapter connected throughout the cycle.",
                                        "请在整个校准周期内保持适配器已连接。"))
            SettingsNote(text: strings.t("Discharge the battery to the configured threshold.",
                                        "将电池放电至设定阈值。"), symbol: "arrow.down.circle")
            SettingsNote(text: strings.t("Charge the battery to 100%.",
                                        "将电池充至 100%。"), symbol: "arrow.up.circle")
            SettingsNote(text: strings.t("Hold at 100% for the configured duration.",
                                        "按设定时长保持在 100%。"), symbol: "clock")
            SettingsNote(text: strings.t("Discharge toward the previous limit, then restore your settings.",
                                        "放电至之前的上限附近，然后恢复原有设置。"), symbol: "arrow.counterclockwise")
        }
    }

    private func phaseTitle(_ phase: String) -> String {
        switch phase {
        case "DischargeToThreshold": strings.t("Discharging to Threshold", "放电至阈值")
        case "ChargeToFull": strings.t("Charging to Full", "正在充至满电")
        case "HoldAfterFull": strings.t("Holding at Full Charge", "保持满电")
        case "DischargeAfterHold": strings.t("Discharging to Previous Limit", "放电至之前的上限")
        case "RestoreAndFinish": strings.t("Restoring Previous Settings", "恢复原有设置")
        case "Error": strings.t("Calibration Stopped", "校准已停止")
        default: strings.status.unknown
        }
    }

    private func completedStages(for phase: String) -> Double? {
        switch phase {
        case "DischargeToThreshold": 0
        case "ChargeToFull": 1
        case "HoldAfterFull": 2
        case "DischargeAfterHold": 3
        case "RestoreAndFinish": 4
        default: nil
        }
    }
}
