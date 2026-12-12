import BrimCore
import SwiftUI

struct ProtectionSettingsView: View {
    let store: BrimStore
    let preferences: AppPreferences

    private var strings: BrimL10n { preferences.strings }
    private var state: TelemetryState? { store.snapshot?.state }
    private var config: DaemonConfig? { state?.config }
    private var capabilities: Capabilities? { state?.capabilities }
    private var connectionIssue: String? { store.settingsConnectionIssue(strings) }
    private var busy: Bool { store.isPerformingAction }
    private var lowPower: LowPowerStatus? { state?.lowPowerMode ?? store.lowPowerStatus }
    private var heatEnabled: Bool { config?.heatProtectionEnabled == true }

    var body: some View {
        Form {
            heatSection
            sleepSection
            lowPowerSection
            ledSection

            if let error = store.actionError {
                SettingsActionError(summary: strings.errors.actionFailed, detail: error)
            }
        }
        .formStyle(.grouped)
        .focusEffectDisabled()
        .task(id: store.connection) {
            if store.connection == .connected, state?.lowPowerMode == nil {
                await store.refreshLowPowerMode()
            }
        }
    }

    private var heatSection: some View {
        let issue = connectionIssue ?? (capabilities?.chargingControl == true ? nil : strings.t(
            "Heat Protection requires charge control on this Mac.",
            "此 Mac 需支持充电控制才能使用高温保护。"
        ))
        let unit = preferences.temperatureUnit
        let temperature = state?.batteryTemperatureC ?? store.snapshot?.power?.battery.temperatureC

        return Section(strings.status.heatProtection) {
            LabeledContent(strings.dashboard.temperature) {
                HStack(spacing: 8) {
                    if state?.heatProtectionActive == true {
                        SettingsBadge(title: strings.t("Protection Active", "保护已激活"), tint: .orange)
                    }
                    Text(temperature.map { unit.format($0) } ?? strings.t("Unavailable", "不可用"))
                        .monospacedDigit()
                }
            }

            Toggle(strings.t("Pause Charging When Hot", "过热时暂停充电"), isOn: Binding(
                get: { heatEnabled },
                set: { enabled in Task { await store.setHeatProtection(enabled: enabled) } }
            ))
            .settingsGate(issue, busy: busy)

            SettingsSlider(title: strings.t("Trigger Temperature", "触发温度"),
                           value: config?.heatProtectionThresholdC ?? 35,
                           bounds: 25...50, step: 0.5, display: unit.format) { threshold in
                Task { await store.setHeatProtection(enabled: heatEnabled, thresholdC: threshold) }
            }
            .settingsGate(issue, busy: busy)

            SettingsSlider(title: strings.t("Recovery Hysteresis", "恢复温差"),
                           value: config?.heatProtectionHysteresisC ?? 3,
                           bounds: 1...10, step: 0.5, display: { delta in
                // A Fahrenheit temperature difference has no absolute-temperature offset.
                let value = unit == .celsius ? delta : delta * 9 / 5
                return String(format: "%.1f %@", value, unit.symbol)
            }) { delta in
                Task { await store.setHeatProtection(enabled: heatEnabled, hysteresisC: delta) }
            }
            .settingsGate(issue, busy: busy)

            SettingsNote(text: issue ?? strings.t(
                "Charging can resume once the battery cools below the trigger temperature by this amount.",
                "电池温度降至触发温度以下且达到此温差后，即可恢复充电。"
            ), symbol: issue == nil ? nil : "info.circle")
        }
    }

    private var sleepSection: some View {
        let issue = connectionIssue ?? (capabilities?.sleepHooks == true ? nil : strings.t(
            "The active charge control backend provides no sleep hooks.",
            "当前充电控制后端不提供睡眠控制。"
        ))

        return Section(strings.t("Sleep Protection", "睡眠保护")) {
            Group {
                Toggle(strings.t("Stop Charging when Sleeping", "睡眠时停止充电"), isOn: Binding(
                    get: { config?.disableChargingPreSleep ?? true },
                    set: { enabled in Task { await store.setDisableChargingPreSleep(enabled) } }
                ))
                Toggle(strings.t("Prevent Idle Sleep while Charging", "充电时防止闲置睡眠"), isOn: Binding(
                    get: { config?.preventIdleSleep ?? true },
                    set: { enabled in Task { await store.setPreventIdleSleep(enabled) } }
                ))
                Toggle(strings.t("Prevent System Sleep while Charging", "充电时防止系统睡眠"), isOn: Binding(
                    get: { config?.preventSystemSleep == true },
                    set: { enabled in Task { await store.setPreventSystemSleep(enabled) } }
                ))
                Toggle(strings.t("Turn Display Off When Inactive", "闲置时关闭显示器"), isOn: Binding(
                    get: { config?.allowDisplaySleep ?? true },
                    set: { enabled in Task { await store.setAllowDisplaySleep(enabled) } }
                ))
                SettingsNote(text: strings.t(
                    "Let macOS turn off the display while Brim keeps your Mac awake during charging.",
                    "当 Brim 在充电期间保持 Mac 唤醒时，允许 macOS 关闭显示器。"
                ))
            }
            .settingsGate(issue, busy: busy)

            if let issue { SettingsNote(text: issue, symbol: "info.circle") }
        }
    }

    private var lowPowerSection: some View {
        let issue = connectionIssue ?? (lowPower?.supported == true ? nil : strings.t(
            "Low Power Mode is unavailable on this Mac.",
            "此 Mac 无法使用低电量模式。"
        ))

        return Section(strings.t("Power Mode", "电源模式")) {
            if let lowPower, lowPower.supported {
                LabeledContent(strings.dashboard.lowPowerMode) {
                    SettingsBadge(title: lowPower.active ? strings.t("Active", "已激活")
                                  : strings.t("Inactive", "未激活"))
                }
                LabeledContent(strings.t("Low Power Sources", "启用低电量模式的供电来源"), value: lowPowerSources(lowPower))
            }

            Group {
                if let lowPower, lowPower.supportsHighPower == true {
                    LabeledContent(strings.t("Mode on All Power Sources", "所有供电来源的模式")) {
                        PowerModeSegments(store: store, status: lowPower, strings: strings)
                    }
                } else {
                    Toggle(strings.t("Low Power Mode on All Power Sources", "在所有供电来源下启用低电量模式"),
                           isOn: Binding(
                        get: { lowPower?.batteryActive == true && lowPower?.acActive == true },
                        set: { enabled in Task {
                            if await store.setLowPowerMode(scope: "all", enabled: enabled) != nil,
                               state?.lowPowerMode == nil {
                                await store.refreshLowPowerMode()
                            }
                        } }
                    ))
                }
                Toggle(strings.t("Auto-enable during Discharge", "放电时自动启用"), isOn: Binding(
                    get: { config?.lowPowerModeOnDischarge == true },
                    set: { enabled in Task { await store.setLowPowerModeAuto(onDischarge: enabled) } }
                ))
                Toggle(strings.t("Auto-enable on Battery", "使用电池时自动启用"), isOn: Binding(
                    get: { config?.lowPowerModeOnBattery == true },
                    set: { enabled in Task { await store.setLowPowerModeAuto(onBattery: enabled) } }
                ))
                if config?.lowPowerModeOnBattery == true {
                    let threshold = config?.lowPowerModeBelowPercent ?? 0
                    Toggle(strings.t("Only below a battery level", "仅在电量低于阈值时启用"), isOn: Binding(
                        get: { threshold > 0 },
                        set: { enabled in Task { await store.setLowPowerModeAuto(belowPercent: enabled ? 20 : 0) } }
                    ))
                    if threshold > 0 {
                        SettingsSlider(title: strings.t("Below", "低于"), value: Double(threshold),
                                       bounds: 1...100, display: { "\(Int($0))%" }) { value in
                            Task { await store.setLowPowerModeAuto(belowPercent: Int(value)) }
                        }
                        SettingsNote(text: strings.t("Restores Brim’s change on AC power or at the threshold.",
                                                     "接入电源或回充至阈值后，恢复 Brim 更改的设置。"))
                    }
                }
            }
            .settingsGate(issue, busy: busy)

            if let issue { SettingsNote(text: issue, symbol: "info.circle") }
        }
    }

    private func lowPowerSources(_ status: LowPowerStatus) -> String {
        switch (status.batteryActive, status.acActive) {
        case (true, true): strings.t("Battery and Adapter", "电池和适配器")
        case (true, false): strings.t("Battery", "电池")
        case (false, true): strings.t("Adapter", "适配器")
        case (false, false): strings.t("Off", "关闭")
        }
    }

    private var ledSection: some View {
        let issue = connectionIssue ?? (capabilities?.magSafeLED == true ? nil : strings.t(
            "This Mac does not provide MagSafe LED control.",
            "此 Mac 不支持控制 MagSafe 指示灯。"
        ))

        return Section(strings.t("MagSafe LED", "MagSafe 指示灯")) {
            Group {
                Picker(strings.t("LED Mode", "指示灯模式"), selection: Binding(
                    get: { config?.controlMagSafeLED.flatMap(MagSafeLEDAppEnum.init(rawValue:)) ?? .disabled },
                    set: { mode in Task { await store.setMagSafeLED(mode: mode.rawValue) } }
                )) {
                    Text(strings.t("Sync with Charging", "与充电状态同步")).tag(MagSafeLEDAppEnum.enabled)
                    Text(strings.t("Always Off", "始终关闭")).tag(MagSafeLEDAppEnum.alwaysOff)
                    Text(strings.t("System Default", "系统默认")).tag(MagSafeLEDAppEnum.disabled)
                }

                Toggle(strings.t("Turn off LED while Sleeping", "睡眠时关闭指示灯"), isOn: Binding(
                    get: { config?.turnOffMagSafeLEDOnSleep == true },
                    set: { enabled in Task { await store.setMagSafeLEDSleepOff(enabled) } }
                ))
            }
            .settingsGate(issue, busy: busy)

            if let issue { SettingsNote(text: issue, symbol: "info.circle") }
        }
    }
}
