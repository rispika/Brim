import BrimCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, charging, protection, schedule, calibration, appearance, shortcuts, diagnostics

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .charging: "battery.75percent"
        case .protection: "shield.lefthalf.filled"
        case .schedule: "calendar"
        case .calibration: "gauge.with.dots.needle.67percent"
        case .appearance: "paintbrush"
        case .shortcuts: "command"
        case .diagnostics: "stethoscope"
        }
    }

    func title(_ strings: BrimL10n) -> String {
        switch self {
        case .general: strings.sections.general
        case .charging: strings.sections.charging
        case .protection: strings.t("Protection & Sleep", "保护与睡眠")
        case .schedule: strings.t("Schedule", "定时任务")
        case .calibration: strings.t("Calibration", "电池校准")
        case .appearance: strings.t("Appearance & Notifications", "外观与通知")
        case .shortcuts: strings.t("Shortcuts & Hotkeys", "快捷指令与热键")
        case .diagnostics: strings.t("Diagnostics", "诊断")
        }
    }
}

struct SettingsView<DiagnosticsContent: View>: View {
    let store: BrimStore
    let preferences: AppPreferences
    let loginItemService: LoginItemService
    let notificationService: NotificationService
    let globalHotkeyService: GlobalHotkeyService
    @ViewBuilder let diagnosticsContent: () -> DiagnosticsContent

    @State private var selection: SettingsSection? = .general

    var body: some View {
        let strings = preferences.strings
        let section = selection ?? .general

        VStack(spacing: 0) {
            BrimWindowHeader(
                title: strings.settingsTitle,
                subtitle: section.title(strings)
            )
            HStack(spacing: 0) {
                sidebarContainer(strings: strings)
                    .frame(width: 218)

                detail(section)
                    .scrollContentBackground(.hidden)
                    .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 750, idealWidth: 840, minHeight: 480, idealHeight: 590)
    }

    @ViewBuilder
    private func sidebarContainer(strings: BrimL10n) -> some View {
        if #available(macOS 26.0, *) {
            sidebar(strings: strings)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .padding(.leading, 10)
                .padding(.vertical, 10)
        } else {
            sidebar(strings: strings)
                .background(Color.primary.opacity(0.03))
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.6)
                }
        }
    }

    private func sidebar(strings: BrimL10n) -> some View {
        ScrollView {
            VStack(spacing: 3) {
                ForEach(SettingsSection.allCases) { item in
                    let isSelected = (selection ?? .general) == item
                    Button {
                        selection = item
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                .frame(width: 18)
                            Text(item.title(strings))
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.09))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    }
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
            .padding(10)
        }
        .accessibilityLabel(strings.t("Settings Sections", "设置分类"))
    }

    @ViewBuilder
    private func detail(_ section: SettingsSection) -> some View {
        switch section {
        case .general:
            GeneralSettingsView(store: store, preferences: preferences, loginItemService: loginItemService)
        case .charging:
            ChargingSettingsView(store: store, preferences: preferences)
        case .protection:
            ProtectionSettingsView(store: store, preferences: preferences)
        case .schedule:
            ScheduleSettingsView(store: store, preferences: preferences)
        case .calibration:
            CalibrationSettingsView(store: store, preferences: preferences)
        case .appearance:
            AppearanceSettingsView(preferences: preferences, notificationService: notificationService)
        case .shortcuts:
            ShortcutsSettingsView(preferences: preferences, globalHotkeyService: globalHotkeyService)
        case .diagnostics:
            diagnosticsContent()
        }
    }
}

extension BrimStore {
    func settingsConnectionIssue(_ strings: BrimL10n) -> String? {
        switch connection {
        case .connected:
            if snapshot?.state != nil { return nil }
            return strings.status.batteryStatusUnavailable
        case .connecting: return strings.status.connecting
        case .daemonNotRunning: return strings.errors.daemonNotRunning
        case .permissionDenied: return strings.errors.permissionDenied
        case .error: return strings.status.connectionError
        }
    }
}

struct SettingsNote: View {
    let text: String
    var symbol: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

struct SettingsActionError: View {
    let summary: String
    let detail: String

    var body: some View {
        SettingsNote(text: summary, symbol: "exclamationmark.circle")
            .help(detail)
            .accessibilityHint(detail)
    }
}

struct SettingsBadge: View {
    let title: String
    var tint: Color = .secondary

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

extension View {
    func settingsGate(_ reason: String?, busy: Bool = false) -> some View {
        disabled(reason != nil || busy)
            .help(reason ?? "")
    }
}

/// Uses a local draft while dragging, then writes the setting once on release.
struct SettingsSlider: View {
    let title: String
    let value: Double
    let bounds: ClosedRange<Double>
    var step: Double = 1
    let display: (Double) -> String
    let commit: (Double) -> Void

    @State private var draft: Double?

    var body: some View {
        let currentDraft = draft.map { min(max($0, bounds.lowerBound), bounds.upperBound) }
        let sliderValue = Binding(
            get: { min(max(draft ?? value, bounds.lowerBound), bounds.upperBound) },
            set: { newValue in
                if draft != nil {
                    draft = newValue
                } else if newValue != value {
                    commit(newValue)
                }
            }
        )

        LabeledContent {
            HStack(spacing: 12) {
                Slider(value: sliderValue, in: bounds, step: step) {
                    Text(title)
                } onEditingChanged: { editing in
                    if editing {
                        draft = sliderValue.wrappedValue
                    } else if draft != nil {
                        let result = sliderValue.wrappedValue
                        draft = nil
                        if result != value { commit(result) }
                    }
                }
                .labelsHidden()
                .accessibilityLabel(title)
                .accessibilityValue(display(currentDraft ?? value))
                .frame(minWidth: 105, idealWidth: 150, maxWidth: 190)
                Text(display(currentDraft ?? value))
                    .monospacedDigit()
                    .frame(minWidth: 52, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        } label: {
            Text(title)
        }
    }
}

extension BrimL10n {
    var settingsLocale: Locale { Locale(identifier: isChinese ? "zh_CN" : "en") }
}

func settingsDaemonDate(_ raw: String) -> Date? {
    let format = Date.ISO8601FormatStyle()
    let date = (try? format.parse(raw))
        ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
    guard let date, date > .distantPast else { return nil }
    return date
}
