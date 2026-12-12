import AppKit
import BrimCore
import SwiftUI

struct GeneralSettingsView: View {
    let store: BrimStore
    @Bindable var preferences: AppPreferences
    let loginItemService: LoginItemService

    private var strings: BrimL10n { preferences.strings }
    private var capabilities: Capabilities? { store.snapshot?.state?.capabilities }
    private var adapterEnabled: Bool { store.snapshot?.state?.config?.adapterMode == true }

    private var adapterIssue: String? {
        if let connectionIssue = store.settingsConnectionIssue(strings) { return connectionIssue }
        switch capabilities?.chargeControlMode {
        case .adapter:
            return nil
        case .native, .unsupported:
            if capabilities?.adapterControl == true { return nil }
            fallthrough
        default:
            return strings.t(
                "Adapter Mode requires adapter power control on a Mac without a dedicated hardware charging backend.",
                "适配器模式适用于没有专用硬件充电后端且支持适配器供电控制的 Mac。"
            )
        }
    }

    var body: some View {
        Form {
            loginSection

            Section(strings.sections.general) {
                LabeledContent(strings.settings.language) {
                    Picker(strings.settings.language, selection: $preferences.language) {
                        Text(strings.settings.languageSystem).tag(AppLanguage.system)
                        Text("English").tag(AppLanguage.english)
                        Text("简体中文").tag(AppLanguage.simplifiedChinese)
                    }
                    .settingsSegmentedPicker()
                }

                LabeledContent(strings.settings.temperatureUnit) {
                    Picker(strings.settings.temperatureUnit, selection: $preferences.temperatureUnit) {
                        ForEach(TemperatureUnit.allCases) { unit in
                            Text(strings.settings.temperatureUnitLabel(unit)).tag(unit)
                        }
                    }
                    .settingsSegmentedPicker()
                }

                Toggle(
                    strings.t("Prefer Hardware Battery Percentage", "优先使用硬件电量百分比"),
                    isOn: $preferences.preferHardwareCharge
                )
            }

            AwarenessSettings(strings: strings)
            PortableSettings(store: store, preferences: preferences)
            backendSection
        }
        .formStyle(.grouped)
        .onAppear { loginItemService.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !loginItemService.isWorking { loginItemService.refresh() }
        }
    }

    private var loginSection: some View {
        Section(strings.t("Startup", "启动")) {
            Toggle(strings.t("Launch at Login", "登录时启动"), isOn: Binding(
                get: { loginItemService.isEnabled },
                set: { enabled in Task { await loginItemService.setEnabled(enabled) } }
            ))
            .settingsGate(loginItemService.isSupported ? nil : loginStatus, busy: loginItemService.isWorking)

            SettingsNote(text: loginStatus)

            if let error = loginItemService.errorDescription(strings) {
                SettingsNote(text: error, symbol: "exclamationmark.circle")
            }

            if loginItemService.requiresApproval {
                Button(strings.t("Open Login Items in System Settings", "在系统设置中打开登录项")) {
                    loginItemService.openSystemSettings()
                }
                .controlSize(.regular)
            }
        }
    }

    private var loginStatus: String { loginItemService.statusDescription(strings) }

    private var backendSection: some View {
        Section(strings.t("Charge Control Backend", "充电控制后端")) {
            LabeledContent(strings.t("Active Backend", "当前后端")) {
                SettingsBadge(title: backendTitle)
            }

            Toggle(strings.t("Adapter Mode", "适配器模式"), isOn: Binding(
                get: { adapterEnabled },
                set: { enabled in Task { await store.setAdapterMode(enabled) } }
            ))
            .settingsGate(adapterIssue, busy: store.isPerformingAction)

            SettingsNote(text: strings.t(
                "On supported Macs running macOS 27, Adapter Mode uses adapter power to enforce custom limits and enable Sailing. Native uses macOS charge limits. Automatic Discharge requires independent adapter control, which Brim reserves for enforcing the limit in Adapter Mode.",
                "在运行 macOS 27 的受支持 Mac 上，适配器模式通过管理适配器供电来执行自定义上限，并支持巡航模式。原生模式使用 macOS 的充电上限。自动放电需要独立控制适配器，而在适配器模式下，Brim 会用该控制来执行充电上限。"
            ))

            if let adapterIssue { SettingsNote(text: adapterIssue, symbol: "info.circle") }
            if let error = store.actionError {
                SettingsNote(text: strings.errors.actionFailed, symbol: "exclamationmark.circle")
                    .help(error)
            }
        }
    }

    private var backendTitle: String {
        switch capabilities?.chargeControlMode {
        case .legacy: strings.sections.legacyBackend
        case .firmware: strings.t("Firmware", "固件")
        case .native: strings.t("Native", "原生")
        case .adapter: strings.t("Adapter", "适配器")
        case .unsupported: strings.t("Unsupported", "不支持")
        case .unknown, nil: strings.status.unknown
        }
    }
}
