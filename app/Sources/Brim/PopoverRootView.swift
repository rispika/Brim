import AppKit
import BrimCore
import SwiftUI

struct PopoverRootView: View {
    let actions: PopoverActions
    let preferences: AppPreferences
    let panelState: PanelState
    let togglePin: () -> Void
    let close: () -> Void
    let onOpenDashboard: () -> Void
    let onOpenSettings: (SettingsSection?) -> Void
    let onScheduleCalibration: () -> Void
    let onOpenOnboarding: () -> Void
    let contentHeightChanged: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var headerGlassNS
    @State private var isCalibrationExpanded = true
    @State private var isLayoutMenuHovered = false

    private var store: BrimStore { actions.store }
    private var strings: BrimL10n { preferences.strings }
    private var lowPower: LowPowerStatus? { store.snapshot?.state?.lowPowerMode ?? store.lowPowerStatus }
    private let headerHeight: CGFloat = 38
    private let headerControlSize: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            customHeader

            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 7) {
                        if store.connection == .connected {
                            DaemonVersionBanner(store: store, strings: strings)
                            connectedContent(focusCalibration: {
                                isCalibrationExpanded = true
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    scroll.scrollTo("calibration")
                                }
                            }, revealEnergy: {
                                withAnimation(reduceMotion ? nil : BrimMotion.disclosureExpand) {
                                    panelState.isEnergyExpanded = true
                                }
                                if preferences.popoverLayoutPreset != .powerUser {
                                    preferences.popoverLayoutPreset = .powerUser
                                }
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    scroll.scrollTo("energy-consumers", anchor: .top)
                                }
                            })
                            .modifier(DepartureCard(store: store, strings: strings, open: panelState.isOpen))
                        } else {
                            diagnostics
                            actionFeedback
                        }
                        PeripheralSection(strings: strings, visible: panelState.isOpen, compact: true)
                    }
                    .id("popover-top")
                    .padding(.horizontal, 11)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        contentHeightChanged(height + headerHeight + 2)
                    }
                }
                .scrollIndicators(.never)
                .scrollDisabled(!panelState.needsScroll)
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.top)
                .brimTopScrollEdgeSoft()
                .onChange(of: preferences.popoverLayoutPreset) {
                    if panelState.needsScroll {
                        scroll.scrollTo("popover-top", anchor: .top)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: actions.hasCalibration) {
            if actions.hasCalibration { isCalibrationExpanded = true }
        }
        .onExitCommand(perform: close)
    }

    private var customHeader: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                BrimGlyphMark(size: 15, accent: headerAccent)
                Text("Brim")
                    .font(.system(size: 13.5, weight: .semibold))
                    .tracking(-0.2)
                if store.connection != .connected {
                    Text(store.connection.badgeTitle(strings))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(store.connection == .connecting ? .secondary : Color.orange)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .frame(maxHeight: .infinity)
            .overlay {
                if panelState.isPinned { HeaderDragArea().accessibilityHidden(true) }
            }

            BrimGlassGroup(spacing: 4) {
                HStack(spacing: 4) {
                    layoutMenu
                        .brimGlassID("layout", in: headerGlassNS)

                    BrimChromeIconButton(
                        symbol: "chart.xyaxis.line",
                        help: strings.t("Open Dashboard", "打开仪表盘"),
                        action: onOpenDashboard
                    )
                    .frame(width: headerControlSize, height: headerControlSize)
                    .brimGlassID("dashboard", in: headerGlassNS)
                    BrimChromeIconButton(
                        symbol: "gearshape",
                        help: strings.t("Open Settings", "打开设置"),
                        action: { onOpenSettings(nil) }
                    )
                    .frame(width: headerControlSize, height: headerControlSize)
                    .brimGlassID("settings", in: headerGlassNS)
                    BrimChromeIconButton(
                        symbol: panelState.isPinned ? "pin.fill" : "pin",
                        help: panelState.isPinned ? strings.app.unpinPanel : strings.app.pinPanel,
                        active: panelState.isPinned,
                        action: togglePin
                    )
                    .frame(width: headerControlSize, height: headerControlSize)
                    .brimGlassID("pin", in: headerGlassNS)
                }
            }
        }
        .padding(.horizontal, 11)
        .frame(height: headerHeight)
        .overlay(alignment: .bottom) {
            if #unavailable(macOS 26.0) {
                BrimHairline()
            }
        }
    }

    private var layoutMenu: some View {
        let menu = Menu {
            Picker(strings.t("Popover Layout", "面板布局"),
                   selection: Binding(
                       get: { preferences.popoverLayoutPreset },
                       set: { preferences.popoverLayoutPreset = $0 }
                   )) {
                ForEach(PopoverLayoutPreset.allCases) { preset in
                    Label(preset.label(strings), systemImage: preset.symbol)
                        .tag(preset)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: preferences.popoverLayoutPreset.symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isLayoutMenuHovered ? .primary : .secondary)
                .frame(width: headerControlSize, height: headerControlSize)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: headerControlSize, height: headerControlSize)
        .help(strings.t("Change Popover Layout", "切换面板布局"))
        .accessibilityLabel(strings.t("Popover Layout", "面板布局"))
        .accessibilityValue(preferences.popoverLayoutPreset.label(strings))

        return Group {
            if #available(macOS 26.0, *) {
                menu.glassEffect(.regular.interactive(), in: .circle)
            } else {
                menu
                    .background {
                        let tint: Color = colorScheme == .dark ? .white : .black
                        Circle()
                            .fill(tint.opacity(colorScheme == .dark ? 0.10 : 0.06))
                            .overlay {
                                Circle().strokeBorder(
                                    tint.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.5
                                )
                            }
                            .opacity(isLayoutMenuHovered ? 1 : 0)
                    }
            }
        }
        .onHover { isLayoutMenuHovered = $0 }
        .animation(reduceMotion ? nil : BrimMotion.hover, value: isLayoutMenuHovered)
    }

    private var headerAccent: Color {
        switch store.connection {
        case .connected: .primary
        case .connecting: .secondary
        case .daemonNotRunning, .permissionDenied, .error: .orange
        }
    }

    @ViewBuilder
    private func connectedContent(
        focusCalibration: @escaping () -> Void,
        revealEnergy: @escaping () -> Void
    ) -> some View {
        let snapshot = store.snapshot
        let preset = preferences.popoverLayoutPreset
        if let state = snapshot?.state {
            ChargeHeroCard(
                actions: actions,
                state: state,
                power: snapshot?.power,
                hasCalibration: actions.hasCalibration,
                preferences: preferences,
                isPopoverOpen: panelState.isOpen
            )
            if let smart = state.smart {
                SmartStatusView(store: store, state: state, smart: smart, strings: strings, scheduleCalibration: onScheduleCalibration)
            }
            QuickActionsBar(
                actions: actions,
                state: state,
                strings: strings,
                focusCalibration: focusCalibration,
                onShowEnergyUsers: revealEnergy
            )
            ProtectionStatusStrip(actions: actions, state: state, strings: strings, onOpenSettings: onOpenSettings)
        } else {
            Label(strings.status.batteryStatusUnavailable, systemImage: "battery.0percent")
                .font(.caption)
                .foregroundStyle(.secondary)
                .brimGlassCard()
        }
        actionFeedback

        if let calibration = snapshot?.activeCalibration {
            CalibrationProgressCard(
                calibration: calibration,
                state: snapshot?.state,
                power: snapshot?.power,
                actions: actions,
                panelState: panelState,
                strings: strings,
                isExpanded: $isCalibrationExpanded
            )
            .id("calibration")
        }

        ForEach(widgets(for: preset)) { widget in
            Group {
                switch widget {
                case .powerFlow:
                    if preferences.showPowerFlowInPopover {
                        PowerFlowView(power: snapshot?.power, state: snapshot?.state, panelState: panelState, strings: strings)
                    }
                case .powerMode:
                    if preferences.showPowerModeInPopover, let lowPower, lowPower.supported {
                        PowerModeWidget(actions: actions, status: lowPower, strings: strings)
                    }
                case .energyConsumers:
                    if preferences.showEnergySectionInPopover {
                        EnergyConsumersSection(panelState: panelState, strings: strings)
                            .id("energy-consumers")
                    }
                case .specifications:
                    if preferences.showMetricsFooterInPopover {
                        LiveMetricsFooter(actions: actions, preferences: preferences)
                    }
                }
            }
            .transition(reduceMotion ? .identity : .opacity)
        }
        .animation(reduceMotion ? nil : BrimMotion.morph, value: preset)
    }

    /// Which modules a preset shows, in the user's saved order.
    private func widgets(for preset: PopoverLayoutPreset) -> [PopoverWidgetID] {
        switch preset {
        case .minimalist:
            []
        case .standard:
            [.powerFlow, .specifications]
        case .powerUser:
            preferences.orderedPopoverWidgets
        }
    }

    private var diagnostics: some View {
        let diagnostic = store.connection.diagnostic(strings)
        return VStack(alignment: .leading, spacing: 10) {
            Label(
                diagnostic,
                systemImage: store.connection == .connecting ? "arrow.clockwise" : "exclamationmark.triangle"
            )
            .font(.system(size: 12, weight: .medium))
            .textSelection(.enabled)
            .lineLimit(6)
            .help(diagnostic)

            Text(store.socketPath)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Button(strings.actions.retry, action: store.retry)
                    .disabled(store.connection == .connecting)
                Button(strings.setupDaemonTitle + "…", action: onOpenOnboarding)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
            .focusEffectDisabled()
        }
        .brimGlassCard(elevated: true)
    }

    @ViewBuilder
    private var actionFeedback: some View {
        if let error = actions.actionFailure {
            let message = (error as? DaemonConnectionError).map(strings.errors.summary) ?? strings.errors.actionFailed
            FeedbackBanner(text: message, isError: true, strings: strings)
                .help(error.localizedDescription)
                .id(error.localizedDescription)
        } else if let message = actions.actionMessage(strings) {
            FeedbackBanner(text: message, isError: false, strings: strings)
                .id(message)
        }
    }
}

extension AppPreferences {
    var orderedPopoverWidgets: [PopoverWidgetID] {
        var seen = Set<PopoverWidgetID>()
        return (popoverWidgetOrder + PopoverWidgetID.allCases).filter { seen.insert($0).inserted }
    }
}

private struct FeedbackBanner: View {
    let text: String
    let isError: Bool
    let strings: BrimL10n
    @State private var isDismissed = false

    var body: some View {
        if !isDismissed {
            HStack(spacing: 6) {
                Label(text, systemImage: isError ? "exclamationmark.circle" : "info.circle")
                    .foregroundStyle(isError ? Color.red : .secondary)
                    .lineLimit(3)
                    .help(text)
                Spacer(minLength: 0)
                Button {
                    isDismissed = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(3)
                }
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel(strings.t("Dismiss message", "关闭消息"))
            }
            .font(.caption)
            .monospacedDigit()
            .brimGlassCard(cornerRadius: 10, horizontalPadding: 10, verticalPadding: 7)
        }
    }
}

struct PopoverDisclosureButton<Trailing: View>: View {
    let title: String
    let symbol: String
    let isExpanded: Bool
    let strings: BrimL10n
    @ViewBuilder let trailing: () -> Trailing
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 15)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                trailing()
                PopoverDisclosureChevron(isExpanded: isExpanded)
            }
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityValue(isExpanded ? strings.t("Expanded", "已展开") : strings.t("Collapsed", "已折叠"))
    }
}

struct PopoverDisclosureChevron: View {
    let isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .animation(reduceMotion ? nil : BrimMotion.disclosure(expanding: isExpanded), value: isExpanded)
            .accessibilityHidden(true)
    }
}

struct PopoverHairline: View {
    var body: some View { BrimHairline() }
}

extension View {
    func popoverDisclosureTransition(reduceMotion: Bool) -> some View {
        clipped()
            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -4)))
    }

    func popoverSurface(verticalPadding: CGFloat = 10) -> some View {
        brimGlassCard(horizontalPadding: 13, verticalPadding: verticalPadding)
    }
}

extension DaemonConnectionState {
    func badgeTitle(_ strings: BrimL10n) -> String {
        switch self {
        case .connecting: strings.status.connecting
        case .connected: strings.status.connected
        case .daemonNotRunning: strings.status.daemonUnavailable
        case .permissionDenied: strings.status.permissionDenied
        case .error: strings.status.connectionError
        }
    }

    func diagnostic(_ strings: BrimL10n) -> String {
        switch self {
        case .connecting: strings.t("Waiting for the Brim daemon to respond.", "正在等待 Brim 守护进程响应。")
        case .connected: ""
        case .daemonNotRunning: strings.errors.daemonNotRunning
        case .permissionDenied: strings.errors.permissionDenied
        case .error: strings.errors.transportFailed
        }
    }
}

private extension View {
    @ViewBuilder
    func brimTopScrollEdgeSoft() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    @ViewBuilder
    func brimGlassID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

private struct HeaderDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
