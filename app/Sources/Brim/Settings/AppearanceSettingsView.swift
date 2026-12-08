import AppKit
import BrimCore
import SwiftUI

struct AppearanceSettingsView: View {
    @Bindable var preferences: AppPreferences
    let notificationService: NotificationService

    @State private var isRequestingPermission = false

    private var strings: BrimL10n { preferences.strings }

    var body: some View {
        Form {
            Section(strings.t("App Visibility", "应用显示")) {
                Toggle(strings.t("Show Dock Icon", "显示程序坞图标"), isOn: $preferences.showDockIcon)
                Toggle(strings.t("Hide Menu Bar Icon", "隐藏菜单栏图标"), isOn: $preferences.hideMenuBarIcon)
                SettingsNote(text: strings.t(
                    "Reopen Brim to show the Dashboard, or use your Show Brim Panel hotkey if you’ve set one.",
                    "重新打开 Brim 可进入仪表盘。若已设置「显示 Brim 面板」热键，也可用它打开面板。"
                ))
            }

            iconSection
                .disabled(preferences.hideMenuBarIcon)

            Section(strings.t("Popover", "弹出面板")) {
                Picker(strings.t("Layout Preset", "面板布局"),
                       selection: $preferences.popoverLayoutPreset) {
                    ForEach(PopoverLayoutPreset.allCases) { preset in
                        Text(preset.label(strings)).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                SettingsNote(text: layoutNote)
            }
            widgetSection

            notificationSection
        }
        .formStyle(.grouped)
        .focusEffectDisabled()
        .task { await notificationService.refreshAuthorizationStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !isRequestingPermission else { return }
            Task { await notificationService.refreshAuthorizationStatus() }
        }
    }

    private var widgetSection: some View {
        let widgets = preferences.orderedPopoverWidgets
        return Section(strings.t("Popover Widgets", "弹出面板组件")) {
            ForEach(widgets) { widget in
                let (title, visible) = widgetControl(widget)
                HStack(spacing: 6) {
                    Toggle(title, isOn: visible)
                    BrimChromeIconButton(symbol: "arrow.up", help: strings.t("Move \(title) Up", "上移\(title)"), size: 24) {
                        moveWidget(widget, by: -1)
                    }
                    .disabled(widget == widgets.first)
                    BrimChromeIconButton(symbol: "arrow.down", help: strings.t("Move \(title) Down", "下移\(title)"), size: 24) {
                        moveWidget(widget, by: 1)
                    }
                    .disabled(widget == widgets.last)
                }
            }
        }
    }

    private func widgetControl(_ widget: PopoverWidgetID) -> (String, Binding<Bool>) {
        switch widget {
        case .powerFlow: (strings.t("Power Flow", "功率流向"), $preferences.showPowerFlowInPopover)
        case .powerMode: (strings.t("Power Mode", "电源模式"), $preferences.showPowerModeInPopover)
        case .energyConsumers: (strings.t("Significant Energy", "高耗能应用"), $preferences.showEnergySectionInPopover)
        case .specifications: (strings.sections.specifications, $preferences.showMetricsFooterInPopover)
        }
    }

    private func moveWidget(_ widget: PopoverWidgetID, by offset: Int) {
        var widgets = preferences.orderedPopoverWidgets
        guard let index = widgets.firstIndex(of: widget), widgets.indices.contains(index + offset) else { return }
        widgets.swapAt(index, index + offset)
        preferences.popoverWidgetOrder = widgets
    }

    private var layoutNote: String {
        switch preferences.popoverLayoutPreset {
        case .minimalist:
            strings.t("Charge limit and status only. The shortest panel.",
                      "只保留充电上限与状态，面板最矮。")
        case .standard:
            strings.t("Charge limit, power flow, and a one-line summary. Recommended.",
                      "充电上限、功率流向和单行摘要，推荐日常使用。")
        case .powerUser:
            strings.t("Everything: power mode, top energy users, and full hardware readings.",
                      "全展开：电源模式、高耗能应用与完整硬件读数。")
        }
    }

    private var iconSection: some View {
        Section(strings.t("Menu Bar Icon Style", "菜单栏图标样式")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                ForEach(MenuBarIconStyle.allCases) { style in
                    iconChoice(style)
                }
            }
            .padding(.vertical, 4)

            SettingsNote(text: strings.t(
                "Every style reacts to charging, on-AC holding, Sailing, discharge, heat protection, a 0 W charger, and a disconnected daemon.",
                "每种样式都会随充电、电源直供、巡航、放电、高温保护、0W 断供与守护未连接而变化。"
            ))
        }
    }

    private func iconChoice(_ style: MenuBarIconStyle) -> some View {
        let selected = preferences.menuBarStyle == style
        let title = strings.settings.menuBarStyleLabel(style)
        let shape = RoundedRectangle(cornerRadius: 8)

        return Button {
            preferences.menuBarStyle = style
        } label: {
            VStack(spacing: 7) {
                MenuBarStylePreviewView(style: style, l10n: strings)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 63)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04), in: shape)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var notificationSection: some View {
        let permissionIssue = NotificationService.isRunningInAppBundle ? nil : strings.t(
            "Notification permission is available in the packaged Brim.app.",
            "请在打包后的 Brim.app 中请求通知权限。"
        )

        return Section(strings.sections.notifications) {
            Toggle(strings.settings.notificationsEnabled, isOn: $preferences.notifications.enabled)

            Group {
                Toggle(strings.settings.notifyTopUpComplete, isOn: $preferences.notifications.onTopUpComplete)
                Toggle(strings.settings.notifyHeatProtection, isOn: $preferences.notifications.onHeatProtection)
                Toggle(strings.settings.notifyCalibration, isOn: $preferences.notifications.onCalibration)
                Toggle(strings.settings.notifySchedule, isOn: $preferences.notifications.onSchedule)
                Toggle(strings.settings.notifyDaemonDisconnect, isOn: $preferences.notifications.onDaemonDisconnect)
            }
            .disabled(!preferences.notifications.enabled)

            HStack {
                if notificationService.isAuthorized {
                    Label(strings.t("Permission Granted", "已授予通知权限"), systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Button(strings.t("Request Permission", "请求通知权限")) {
                        isRequestingPermission = true
                        Task {
                            defer { isRequestingPermission = false }
                            await notificationService.requestAuthorizationIfNeeded()
                        }
                    }
                    .settingsGate(permissionIssue, busy: isRequestingPermission)
                }
            }

            if let permissionIssue {
                SettingsNote(text: permissionIssue, symbol: "info.circle")
            } else if !notificationService.isAuthorized, let error = notificationService.errorDescription(strings) {
                SettingsActionError(summary: strings.t(
                    "Brim could not get notification permission. Check Notifications in System Settings.",
                    "Brim 无法获取通知权限。请检查系统设置中的通知选项。"
                ), detail: error)
            }
        }
    }
}
