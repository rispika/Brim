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
    let onOpenSettings: () -> Void
    let onOpenOnboarding: () -> Void
    let contentHeightChanged: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isCalibrationExpanded = true

    private var store: BrimStore { actions.store }
    private var strings: BrimL10n { preferences.strings }
    private var lowPower: LowPowerStatus? { store.snapshot?.state?.lowPowerMode ?? store.lowPowerStatus }
    private let headerHeight: CGFloat = 46

    var body: some View {
        VStack(spacing: 0) {
            customHeader

            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        if store.connection == .connected {
                            connectedContent {
                                isCalibrationExpanded = true
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    scroll.scrollTo("calibration")
                                }
                            }
                        } else {
                            diagnostics
                            actionFeedback
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        contentHeightChanged(height + headerHeight)
                    }
                }
                .defaultScrollAnchor(.top)
            }
        }
        .background {
            // Subtle top glass sheen so the entire panel feels translucent and crisp.
            LinearGradient(
                colors: [
                    colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.42),
                    Color.clear,
                ],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.35)
            )
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: actions.hasCalibration) {
            if actions.hasCalibration { isCalibrationExpanded = true }
        }
        .onExitCommand(perform: close)
    }

    private var customHeader: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                BrimGlyphMark(size: 16, accent: headerAccent)
                Text("Brim")
                    .font(.system(size: 14.5, weight: .semibold))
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

            HStack(spacing: 4) {
                BrimChromeIconButton(
                    symbol: preferences.compactPopoverMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                    help: preferences.compactPopoverMode
                        ? strings.t("Show Popover Widgets", "显示弹出面板组件")
                        : strings.t("Use Compact Popover", "使用紧凑弹出面板"),
                    active: preferences.compactPopoverMode
                ) {
                    preferences.compactPopoverMode.toggle()
                }
                BrimChromeIconButton(
                    symbol: "chart.xyaxis.line",
                    help: strings.t("Open Dashboard", "打开仪表盘"),
                    action: onOpenDashboard
                )
                BrimChromeIconButton(
                    symbol: "gearshape",
                    help: strings.t("Open Settings", "打开设置"),
                    action: onOpenSettings
                )
                BrimChromeIconButton(
                    symbol: panelState.isPinned ? "pin.fill" : "pin",
                    help: panelState.isPinned ? strings.app.unpinPanel : strings.app.pinPanel,
                    active: panelState.isPinned,
                    action: togglePin
                )
            }
        }
        .padding(.horizontal, 14)
        .frame(height: headerHeight)
        .overlay(alignment: .bottom) { BrimHairline() }
    }

    private var headerAccent: Color {
        guard store.connection == .connected, let state = store.snapshot?.state else {
            return store.connection == .connecting ? .secondary : .orange
        }
        return state.presentation(
            battery: store.snapshot?.power?.battery,
            hasCalibration: actions.hasCalibration,
            strings: strings
        ).color
    }

    @ViewBuilder
    private func connectedContent(focusCalibration: @escaping () -> Void) -> some View {
        let snapshot = store.snapshot
        if let state = snapshot?.state {
            ChargeHeroCard(
                state: state,
                power: snapshot?.power,
                hasCalibration: actions.hasCalibration,
                preferences: preferences,
                isPopoverOpen: panelState.isOpen
            )
            ChargeLimitSliderView(actions: actions, state: state, battery: snapshot?.power?.battery, strings: strings)
            QuickActionsBar(actions: actions, state: state, strings: strings, focusCalibration: focusCalibration)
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
                actions: actions,
                panelState: panelState,
                updatedAt: snapshot?.state?.updatedAt,
                strings: strings,
                isExpanded: $isCalibrationExpanded
            )
            .id("calibration")
        }

        if !preferences.compactPopoverMode {
            ForEach(preferences.orderedPopoverWidgets) { widget in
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
                    }
                case .specifications:
                    if preferences.showMetricsFooterInPopover {
                        LiveMetricsFooter(actions: actions, preferences: preferences)
                    }
                }
            }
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
        if let error = actions.actionError {
            FeedbackBanner(text: error, isError: true, strings: strings)
                .id(error)
        } else if let message = actions.actionMessage {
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
            .brimGlassCard(cornerRadius: 10, horizontalPadding: 10, verticalPadding: 7, tint: isError ? .red : nil)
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
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(.easeOut(duration: 0.15), value: isExpanded)
            }
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityValue(isExpanded ? strings.t("Expanded", "已展开") : strings.t("Collapsed", "已折叠"))
    }
}

struct PopoverHairline: View {
    var body: some View { BrimHairline() }
}

extension View {
    func popoverSurface(verticalPadding: CGFloat = 11) -> some View {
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
        case .error(let error): error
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
