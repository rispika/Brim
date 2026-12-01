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
            iconSection

            Section(strings.t("Popover Modules", "弹出面板模块")) {
                Toggle(strings.settings.showPowerFlow, isOn: $preferences.showPowerFlowInPopover)
                Toggle(strings.settings.showEnergySection, isOn: $preferences.showEnergySectionInPopover)
                Toggle(strings.settings.showMetricsFooter, isOn: $preferences.showMetricsFooterInPopover)
            }

            notificationSection
        }
        .formStyle(.grouped)
        .task { await notificationService.refreshAuthorizationStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !isRequestingPermission else { return }
            Task { await notificationService.refreshAuthorizationStatus() }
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
            } else if !notificationService.isAuthorized, let error = notificationService.lastError {
                SettingsActionError(summary: strings.t(
                    "Brim could not get notification permission. Check Notifications in System Settings.",
                    "Brim 无法获取通知权限。请检查系统设置中的通知选项。"
                ), detail: error)
            }
        }
    }
}
