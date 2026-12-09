import BrimCore
import SwiftUI

struct CalibrationSettingsView: View {
    let store: BrimStore
    let preferences: AppPreferences

    private var strings: BrimL10n { preferences.strings }
    private var state: TelemetryState? { store.snapshot?.state }
    private var status: CalibrationStatus? { store.snapshot?.activeCalibration }
    private var configuredTargets: CalibrationTargets { CalibrationTargets(state: state) }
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
    }

    private var statusSection: some View {
        Section(strings.t("Calibration Status", "校准状态")) {
            if let status {
                let presentation = CalibrationPresentation(status: status, targets: CalibrationTargets(status: status, state: state), strings: strings)
                CalibrationHoldClock(status: status, updatedAt: state?.updatedAt) { remaining in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(presentation.headline(remaining))
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(presentation.failed ? Color.red : presentation.paused ? .orange : .primary)
                        if presentation.failed, !status.message.isEmpty {
                            Text(status.message)
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                        if !presentation.detail.isEmpty {
                            SettingsNote(text: presentation.detail)
                        }
                        if let warning = presentation.adapterWarning {
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                calibrationControls(status)
                if let issue { SettingsNote(text: issue, symbol: "info.circle") }
            } else {
                SettingsNote(text: issue ?? strings.t("No calibration is running.", "当前未在进行校准。"),
                             symbol: issue == nil ? nil : "info.circle")
                startButton
            }
        }
    }

    private func calibrationControls(_ status: CalibrationStatus) -> some View {
        HStack(spacing: 8) {
            if status.phase != "Error" {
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
        .controlSize(.regular)
        .disabled(store.connection != .connected || busy)
    }

    private var startButton: some View {
        Button(strings.t("Start Calibration Now", "立即开始校准")) {
            Task { await store.startCalibration() }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        .settingsGate(issue, busy: busy)
    }

    private var parameterSection: some View {
        let threshold = configuredTargets.threshold
        let holdMinutes = configuredTargets.holdMinutes
        return Section(strings.t("Calibration Parameters", "校准参数")) {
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
        let targets = CalibrationTargets(status: status, state: state)
        let presentation = status.map { CalibrationPresentation(status: $0, targets: targets, strings: strings) }
        return Section(strings.t("What to Expect", "校准流程")) {
            ForEach(CalibrationStep.allCases, id: \.self) { step in
                let stepStatus = presentation?.stepStatus(step)
                HStack {
                    Label(step.heading(targets, strings), systemImage: stepStatus == .complete ? "checkmark.circle.fill" : step.symbol)
                        .fontWeight(step == presentation?.step ? .semibold : .regular)
                        .monospacedDigit()
                    Spacer()
                    if let stepStatus, let title = stepStatus.title(strings) {
                        SettingsBadge(title: title, tint: stepStatus.tint)
                    }
                }
                .contentShape(Rectangle())
                .help(step.help(targets, strings))
                .accessibilityHint(step.help(targets, strings))
            }
            SettingsNote(text: CalibrationStep.safetyNote(strings), symbol: "info.circle")
        }
    }
}
