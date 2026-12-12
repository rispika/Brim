import BrimCore
import SwiftUI

struct CalibrationSettingsView: View {
    let store: BrimStore
    let preferences: AppPreferences

    @State private var confirmation = CalibrationConfirmation()
    @State private var cron = ""
    @State private var weekday = 1
    @State private var time = Date()
    private var savedCron: String { state?.config?.cron ?? "" }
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
            scheduleSection
            guideSection

            if let error = store.actionError {
                SettingsActionError(summary: strings.errors.actionFailed, detail: error)
            }
        }
        .formStyle(.grouped)
        .onChange(of: savedCron, initial: true) { _, value in cron = value }
        .calibrationAlert($confirmation, strings: strings, store: store)
    }

    private var scheduleSection: some View {
        Section(strings.t("Recurring Calibration", "周期校准")) {
            HStack {
                Picker(strings.t("Weekly", "每周"), selection: $weekday) {
                    ForEach(0..<7, id: \.self) { day in
                        Text(strings.weekdayNames[day]).tag(day)
                    }
                }
                DatePicker("", selection: $time, displayedComponents: .hourAndMinute)
                    .environment(\.locale, strings.locale)
                    .labelsHidden()
                Button(strings.t("Fill Cron", "填入 Cron")) {
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
                    cron = "\(parts.minute ?? 0) \(parts.hour ?? 0) * * \(weekday)"
                }
            }
            HStack {
                TextField("Cron", text: $cron, prompt: Text("0 9 1 * *"))
                Button(strings.t("Save", "保存")) {
                    let value = cron.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await store.changeCalibrationSchedule(.set(value)) }
                }
                .disabled(cron.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !savedCron.isEmpty {
                if let raw = store.snapshot?.calibration?.scheduledAt, !raw.hasPrefix("0001"),
                   let date = settingsDaemonDate(raw) {
                    LabeledContent(strings.t("Next calibration", "下次校准"), value: date.formatted(.dateTime.month().day().hour().minute().locale(strings.locale)))
                }
                HStack {
                    Button(strings.t("Postpone 1 hour", "延期 1 小时")) {
                        Task { await store.changeCalibrationSchedule(.postponeHour) }
                    }
                    Button(strings.t("Skip next", "跳过本次")) {
                        Task { await store.changeCalibrationSchedule(.skip) }
                    }
                    Button(strings.t("Disable schedule", "关闭计划")) {
                        Task { await store.changeCalibrationSchedule(.set("")) }
                    }
                }
            }
        }
        .settingsGate(issue, busy: busy)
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
            confirmation.request()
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

struct CalibrationConfirmation {
    private(set) var pending = false
    mutating func request() { pending = true }
    mutating func resolve(_ approved: Bool) -> Bool {
        defer { pending = false }
        return pending && approved
    }
}

extension View {
    func calibrationAlert(_ state: Binding<CalibrationConfirmation>, strings: BrimL10n, store: BrimStore) -> some View {
        alert(strings.t("Start calibration?", "开始校准？"), isPresented: Binding(
            get: { state.wrappedValue.pending },
            set: { if !$0 { _ = state.wrappedValue.resolve(false) } }
        )) {
            Button(strings.t("Cancel", "取消"), role: .cancel) {}
            Button(strings.t("Start calibration", "开始校准"), role: .destructive) {
                guard state.wrappedValue.resolve(true) else { return }
                Task { await store.startCalibration() }
            }
        } message: {
            Text(strings.t(
                "Keep your Mac plugged in for several hours. Brim will discharge to a low level, charge to 100%, hold at full charge, then return to your limit.",
                "请保持连接电源数小时。Brim 会先放电至低电量，再充至 100%，满电保持后回落至设定上限。"
            ))
        }
    }
}

extension BrimL10n {
    var weekdayNames: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar.weekdaySymbols
    }
}
