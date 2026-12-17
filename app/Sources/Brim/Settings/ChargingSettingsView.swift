import BrimCore
import SwiftUI

struct ChargingSettingsView: View {
    let store: BrimStore
    let preferences: AppPreferences

    @State private var isSavingSailing = false
    @State private var sailingError: String?

    private var strings: BrimL10n { preferences.strings }
    private var state: TelemetryState? { store.snapshot?.state }
    private var config: DaemonConfig? { state?.config }
    private var capabilities: Capabilities? { state?.capabilities }
    private var busy: Bool { store.isPerformingAction || isSavingSailing }
    private var upperLimit: Int { store.pendingLimit ?? state?.upperLimit ?? 80 }
    private var sailingDelta: Int {
        config?.lowerLimitDelta ?? state.map { max(0, $0.upperLimit - $0.lowerLimit) } ?? 0
    }
    private var maxSailingDelta: Int { max(0, min(30, upperLimit - 10)) }
    private var autoDischarge: Bool { config?.autoDischarge == true }

    var body: some View {
        Form {
            limitSection
            sailingSection
            dischargeSection
            pauseSection
            if capabilities?.chargeControlMode == .native {
                let noDrainIssue = store.settingsConnectionIssue(strings) ?? (capabilities?.nativeExactTargets == true
                    ? nil : strings.t("No-Drain requires Native charge control with exact targets.",
                                      "防放电策略需要支持精确目标电量的原生充电控制。"))

                Toggle(strings.t("No-Drain Policy", "防放电策略"), isOn: Binding(
                    get: { config?.noDrain == true },
                    set: { enabled in Task { await store.setNoDrain(enabled) } }
                ))
                .settingsGate(noDrainIssue, busy: busy)

                SettingsNote(text: noDrainIssue ?? strings.t(
                    "Hold the native charge ceiling without draining the battery above the limit.",
                    "保持原生充电上限，同时避免在电量高于上限时主动放电。"
                ), symbol: noDrainIssue == nil ? nil : "info.circle")
            }

            if let error = store.actionError {
                SettingsActionError(summary: strings.errors.actionFailed, detail: error)
            }
        }
        .formStyle(.grouped)
    }

    private var limitIssue: String? {
        store.settingsConnectionIssue(strings) ?? (store.availableLimits.isEmpty
            ? strings.dashboard.chargeControlUnavailable : nil)
    }

    private var limitSection: some View {
        Section(strings.dashboard.chargeLimit) {
            let limits = store.availableLimits
            let workingLimit = limits.firstIndex(of: upperLimit)
            let next = limits.first { $0 > upperLimit }
            let previous = limits.last { $0 < upperLimit }

            Stepper {
                LabeledContent(strings.t("Upper Charge Limit", "充电上限"),
                               value: state == nil ? "—" : "\(upperLimit)%")
                    .monospacedDigit()
            } onIncrement: {
                if let next { store.scheduleLimit(next) }
            } onDecrement: {
                if let previous { store.scheduleLimit(previous) }
            }
            .settingsGate(limitIssue, busy: busy || store.isToppingUp)

            if limits.count > 1 {
                SettingsSlider(title: strings.t("Adjust Limit", "调整上限"),
                               value: Double(workingLimit ?? limits.firstIndex { $0 >= upperLimit } ?? limits.count - 1),
                               bounds: 0...Double(limits.count - 1),
                               display: { "\(limits[Int($0)])%" }) {
                    store.scheduleLimit(limits[Int($0)])
                }
                .disabled(busy || store.isToppingUp)
            }

            if let limitIssue {
                SettingsNote(text: limitIssue, symbol: "info.circle")
            } else if store.isToppingUp {
                SettingsNote(text: strings.t("End the active top-up to change the limit.",
                                             "请结束当前充电任务后再调整上限。"))
            } else if capabilities?.chargeControlMode == .native && capabilities?.supportedLimits?.isEmpty == false {
                SettingsNote(text: strings.t("This Mac uses the limits offered by macOS.",
                                             "此 Mac 使用 macOS 提供的充电上限。"))
            }
        }
    }

    private var sailingIssue: String? {
        if let connectionIssue = store.settingsConnectionIssue(strings) { return connectionIssue }
        if capabilities?.chargeControlMode == .native {
            return strings.t("Native charge control manages its own recharge threshold. Switch to Adapter Mode on supported Macs to use Sailing.",
                             "原生充电控制会自行管理恢复充电的阈值。受支持的 Mac 可切换到适配器模式以使用巡航模式。")
        }
        if let limitIssue { return limitIssue }
        if maxSailingDelta == 0 {
            return strings.t("Raise the upper limit above 10% to set a Sailing range.",
                             "将充电上限调到 10% 以上即可设置巡航区间。")
        }
        return nil
    }

    private var sailingSection: some View {
        Section(strings.status.sailing) {
            if capabilities?.chargeControlMode != .native {
                SettingsSlider(title: strings.t("Sailing Range", "巡航区间幅度"),
                               value: Double(sailingDelta),
                               bounds: 0...Double(max(1, maxSailingDelta)),
                               display: { "\(Int($0))%" }) { saveSailing(Int($0)) }
                    .settingsGate(sailingIssue, busy: busy || store.pendingLimit != nil)
            }

            if let state, capabilities?.chargingControl == true,
               capabilities?.chargeControlMode != .native {
                let lower = store.pendingLimit == nil ? state.lowerLimit : max(10, upperLimit - sailingDelta)
                LabeledContent(strings.t("Sailing Window", "巡航区间"),
                               value: "\(lower)% – \(upperLimit)%")
                    .monospacedDigit()
            }

            SettingsNote(text: sailingIssue ?? strings.t(
                "Charging resumes at the lower edge of this range. Set the range to 0% to turn Sailing off.",
                "电量降至区间下限时会恢复充电。将幅度设为 0% 可关闭巡航模式。"
            ), symbol: sailingIssue == nil ? nil : "info.circle")

            if let sailingError {
                SettingsActionError(summary: strings.errors.actionFailed, detail: sailingError)
            }
        }
    }

    private var dischargeSection: some View {
        let connectionIssue = store.settingsConnectionIssue(strings)
        let adapterIssue = connectionIssue ?? (capabilities?.adapterControl == true ? nil : strings.t(
            "Automatic Discharge requires independent control of adapter power.",
            "自动放电需要能够独立控制适配器供电。"
        ))
        let clamshellIssue = connectionIssue
            ?? (capabilities?.adapterControl == true || capabilities?.chargeControlMode == .adapter
                ? nil : strings.t("Discharging with the lid closed requires adapter power control.",
                                  "合盖放电需要适配器供电控制。"))

        return Section(strings.t("Automatic Discharge", "自动放电")) {
            Toggle(strings.t("Automatic Discharge", "自动放电"), isOn: Binding(
                get: { autoDischarge },
                set: { enabled in Task { await store.setAutoDischarge(enabled: enabled) } }
            ))
            .settingsGate(adapterIssue, busy: busy)

            Stepper(value: Binding(
                get: { config?.autoDischargeMinBattery ?? 15 },
                set: { floor in
                    Task { await store.setAutoDischarge(enabled: autoDischarge, minBattery: floor) }
                }
            ), in: 5...50) {
                LabeledContent(strings.t("Emergency Minimum Battery Floor", "紧急最低电量"),
                               value: "\(config?.autoDischargeMinBattery ?? 15)%")
            }
            .settingsGate(adapterIssue, busy: busy)

            SettingsNote(text: adapterIssue ?? strings.t(
                "During automatic discharge, Brim restores wall power at or below this battery level.",
                "自动放电期间，电量达到或低于此值时，Brim 会恢复外接电源供电。"
            ), symbol: adapterIssue == nil ? nil : "info.circle")

            Toggle(strings.t("Discharge in Clamshell Mode", "合盖时放电"), isOn: Binding(
                get: { config?.preventSleepOnAdapterDisable == true },
                set: { enabled in Task { await store.setPreventSleepOnAdapterDisable(enabled) } }
            ))
            .settingsGate(clamshellIssue, busy: busy)

            SettingsNote(text: clamshellIssue ?? strings.t(
                "Keep the Mac awake while the adapter is disabled and the lid is closed.",
                "适配器停止供电且 Mac 合盖时保持唤醒。"
            ), symbol: clamshellIssue == nil ? nil : "info.circle")
        }
    }

    private var pauseSection: some View {
        let until = config?.disableUntil.flatMap { settingsDaemonDate($0) }
        let pauseIssue = limitIssue ?? (upperLimit == 100 && (until ?? .distantPast) <= .now
            ? strings.t("Set a charge limit below 100% before pausing it.", "请先将充电上限设为低于 100%。")
            : nil)

        return Section(strings.t("Pause Charge Limit", "暂停充电上限")) {
            HStack(spacing: 8) {
                ForEach([1, 2, 4], id: \.self) { hours in
                    Button(strings.t("Pause \(hours)h", "暂停 \(hours) 小时")) {
                        Task { await store.disable(for: "\(hours)h") }
                    }
                }
            }
            .controlSize(.regular)
            .settingsGate(pauseIssue, busy: busy || store.pendingLimit != nil)

            if let until, until > .now, pauseIssue == nil {
                LabeledContent(strings.t("Paused Until", "暂停至"),
                               value: until.formatted(.dateTime.month().day().hour().minute()
                                   .locale(strings.locale)))
            }

            SettingsNote(text: pauseIssue ?? strings.t(
                "Allow charging to 100% temporarily. Brim restores the previous limit when the pause ends.",
                "暂时允许充电至 100%。暂停结束后，Brim 会恢复之前的上限。"
            ), symbol: pauseIssue == nil ? nil : "info.circle")
        }
    }

    private func saveSailing(_ delta: Int) {
        guard sailingIssue == nil, !busy, store.pendingLimit == nil,
              (0...maxSailingDelta).contains(delta) else { return }
        isSavingSailing = true
        sailingError = nil
        Task {
            defer { isSavingSailing = false }
            do {
                // The store refreshes on the daemon's lower_limit.updated event.
                _ = try await DaemonClient(socketPath: store.socketPath).setLowerLimitDelta(delta)
            } catch {
                sailingError = error.localizedDescription
            }
        }
    }
}
