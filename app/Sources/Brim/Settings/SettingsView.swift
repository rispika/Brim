import BrimCore
import SwiftUI

enum SettingsMetrics {
    static let sidebarWidth: CGFloat = 222
    static let sidebarListInset: CGFloat = 7
    static let sidebarRowInset: CGFloat = 5
    static let sidebarIconWidth: CGFloat = 16
    static let sidebarIconSpacing: CGFloat = 7
    static let sidebarTitleSize: CGFloat = 12.5
    static let cardInset: CGFloat = 10
    static let cardCornerRadius: CGFloat = 20
    static let segmentedControlWidth: CGFloat = 264
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case charging, protection, automation, appearance, shortcuts, support

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .charging: "battery.75percent"
        case .protection: "shield.lefthalf.filled"
        case .automation: "calendar"
        case .appearance: "paintbrush"
        case .shortcuts: "command"
        case .support: "gearshape"
        }
    }

    func title(_ strings: BrimL10n) -> String {
        switch self {
        case .charging: strings.sections.chargeControl
        case .protection: strings.sections.batteryProtection
        case .automation: strings.sections.automation
        case .appearance: strings.sections.appearanceAndPopover
        case .shortcuts: strings.sections.shortcuts
        case .support: strings.t("General & Support", "通用与支持")
        }
    }
}

/// Sub-pages inside the merged tabs.
enum SettingsSubPage: String, Identifiable {
    case primary, secondary, tertiary
    var id: String { rawValue }
}

@Observable final class SettingsRoute {
    var section: SettingsSection = .charging
    var automationSubPage: SettingsSubPage = .primary
}

struct SettingsView<DiagnosticsContent: View>: View {
    let store: BrimStore
    let preferences: AppPreferences
    let loginItemService: LoginItemService
    let notificationService: NotificationService
    let globalHotkeyService: GlobalHotkeyService
    @ViewBuilder let diagnosticsContent: () -> DiagnosticsContent

    var route = SettingsRoute()
    @State private var hoveredSection: SettingsSection?
    @State private var supportSubPage: SettingsSubPage = .primary
    @Namespace private var sidebarNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let strings = preferences.strings
        let section = route.section

        HStack(spacing: 0) {
            sidebarContainer(strings: strings)
                .frame(width: SettingsMetrics.sidebarWidth)

            detailContainer(section: section, strings: strings)
                .frame(minWidth: 538, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, idealWidth: 840, minHeight: 520, idealHeight: 590)
        .overlay(alignment: .top) {
            if #available(macOS 26.0, *) {
                WindowTitleDragArea().frame(height: SettingsMetrics.cardInset)
            }
        }
    }

    @ViewBuilder
    private func sidebarContainer(strings: BrimL10n) -> some View {
        if #available(macOS 26.0, *) {
            sidebar(strings: strings, topClearance: 34)
                .glassEffect(.regular, in: .rect(cornerRadius: SettingsMetrics.cardCornerRadius))
                .padding(SettingsMetrics.cardInset)
        } else {
            sidebar(strings: strings, topClearance: 44)
                .background(Color.primary.opacity(0.03))
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.6)
                }
        }
    }

    private func sidebar(strings: BrimL10n, topClearance: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: topClearance)
                .overlay {
                    WindowTitleDragArea().allowsHitTesting(true)
                }

            HStack(spacing: 8) {
                BrimGlyphMark(size: 14)
                Text(strings.settingsTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            .background {
                Color.clear.overlay {
                    WindowTitleDragArea().allowsHitTesting(true)
                }
            }

            ScrollView {
                VStack(spacing: 3) {
                    ForEach(SettingsSection.allCases) { item in
                        let isSelected = route.section == item
                        let isHovered = hoveredSection == item
                        Button {
                            selectSection(item)
                        } label: {
                            HStack(spacing: SettingsMetrics.sidebarIconSpacing) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .frame(width: SettingsMetrics.sidebarIconWidth)
                                    .accessibilityHidden(true)
                                Text(item.title(strings))
                                    .font(.system(size: SettingsMetrics.sidebarTitleSize,
                                                  weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, SettingsMetrics.sidebarRowInset)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    sidebarSelectionHighlight
                                        .matchedGeometryEffect(id: "settings-selection", in: sidebarNS)
                                }
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .opacity(isHovered && !isSelected ? 1 : 0)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            if hovering {
                                hoveredSection = item
                            } else if hoveredSection == item {
                                hoveredSection = nil
                            }
                        }
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, SettingsMetrics.sidebarListInset)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
        }
        .accessibilityLabel(strings.t("Settings Sections", "设置分类"))
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
    }

    @ViewBuilder
    private var sidebarSelectionHighlight: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        if #available(macOS 26.0, *) {
            shape
                .fill(Color.primary.opacity(0.04))
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 11))
        } else {
            shape
                .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                .overlay {
                    shape.strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                }
        }
    }

    private func selectSection(_ item: SettingsSection) {
        if reduceMotion {
            route.section = item
        } else {
            withAnimation(.spring(duration: 0.20, bounce: 0)) {
                route.section = item
            }
        }
    }

    private func moveSelection(by offset: Int) {
        let all = SettingsSection.allCases
        let current = route.section
        guard let index = all.firstIndex(of: current) else { return }
        let nextIndex = min(max(index + offset, 0), all.count - 1)
        guard nextIndex != index else { return }
        selectSection(all[nextIndex])
    }

    @ViewBuilder
    private func detailContainer(section: SettingsSection, strings: BrimL10n) -> some View {
        if #available(macOS 26.0, *) {
            let shape = RoundedRectangle(cornerRadius: SettingsMetrics.cardCornerRadius, style: .continuous)
            detailPanel(section: section, strings: strings)
                .background(detailSurface(darkOpacity: 0.54, lightOpacity: 0.68))
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(BrimGlass.specularRim(for: colorScheme, emphasis: 0.72), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .padding([.top, .trailing, .bottom], SettingsMetrics.cardInset)
        } else {
            detailPanel(section: section, strings: strings)
                .background(detailSurface(darkOpacity: 0.50, lightOpacity: 0.60))
        }
    }

    private func detailSurface(darkOpacity: Double, lightOpacity: Double) -> Color {
        colorScheme == .dark
            ? Color(red: 0.09, green: 0.10, blue: 0.12).opacity(darkOpacity)
            : Color(red: 0.96, green: 0.97, blue: 0.98).opacity(lightOpacity)
    }

    private func detailPanel(section: SettingsSection, strings: BrimL10n) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: section.symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(section.title(strings))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.leading, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 46)
            .background {
                Color.clear.overlay {
                    WindowTitleDragArea().allowsHitTesting(true)
                }
            }

            BrimHairline()

            ZStack {
                detail(section)
                    .scrollContentBackground(.hidden)
                    .id(section)
                    .transition(reduceMotion ? .identity : .opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: section)
        }
    }

    @ViewBuilder
    private func detail(_ section: SettingsSection) -> some View {
        switch section {
        case .charging:
            ChargingSettingsView(store: store, preferences: preferences)
        case .protection:
            ProtectionSettingsView(store: store, preferences: preferences)
        case .automation:
            SettingsSubTabs(
                options: [
                    (.primary, strings_t("Schedule", "定时任务")),
                    (.secondary, strings_t("Calibration", "电池校准")),
                ],
                selection: Bindable(route).automationSubPage
            ) {
                switch route.automationSubPage {
                case .secondary:
                    CalibrationSettingsView(store: store, preferences: preferences)
                default:
                    ScheduleSettingsView(store: store, preferences: preferences)
                }
            }
        case .appearance:
            AppearanceSettingsView(preferences: preferences, notificationService: notificationService)
        case .shortcuts:
            ShortcutsSettingsView(preferences: preferences, globalHotkeyService: globalHotkeyService)
        case .support:
            SettingsSubTabs(
                options: [
                    (.primary, strings_t("General", "通用")),
                    (.secondary, strings_t("Diagnostics", "诊断")),
                    (.tertiary, strings_t("Open Source", "开源与支持")),
                ],
                selection: $supportSubPage
            ) {
                switch supportSubPage {
                case .primary:
                    GeneralSettingsView(store: store, preferences: preferences,
                                        loginItemService: loginItemService)
                case .secondary:
                    diagnosticsContent()
                case .tertiary:
                    OpenSourceSettingsView(preferences: preferences)
                }
            }
        }
    }

    private func strings_t(_ english: String, _ chinese: String) -> String {
        preferences.strings.t(english, chinese)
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
    func settingsSegmentedPicker() -> some View {
        pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.regular)
            .frame(width: SettingsMetrics.segmentedControlWidth)
    }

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
                .frame(width: 168)
                Text(display(currentDraft ?? value))
                    .monospacedDigit()
                    .frame(minWidth: 56, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        } label: {
            Text(title)
        }
    }
}

extension BrimL10n {
}

func settingsDaemonDate(_ raw: String) -> Date? {
    let format = Date.ISO8601FormatStyle()
    let date = (try? format.parse(raw))
        ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
    guard let date, date > .distantPast else { return nil }
    return date
}
