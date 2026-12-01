import AppKit
import BrimCore
import SwiftUI

struct PopoverRootView: View {
    let actions: PopoverActions
    let panelState: PanelState
    let togglePin: () -> Void
    let close: () -> Void
    let openDashboard: () -> Void
    let openSettings: () -> Void
    let contentHeightChanged: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isCalibrationExpanded = true

    private var store: BrimStore { actions.store }
    private let headerHeight: CGFloat = 46
    private let footerHeight: CGFloat = 36

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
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
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        contentHeightChanged(height + headerHeight + footerHeight)
                    }
                }
                .defaultScrollAnchor(.top)
            }

            PopoverUtilityFooter(connection: store.connection, version: store.snapshot?.state?.version,
                                 openDashboard: openDashboard, openSettings: openSettings)
                .frame(height: footerHeight)
                .overlay(alignment: .top) { PopoverHairline() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { noticeOverlay }
        .onChange(of: actions.hasCalibration) {
            if actions.hasCalibration { isCalibrationExpanded = true }
        }
        .onExitCommand(perform: close)
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("Brim")
                    .font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 4)
            }
            .frame(maxHeight: .infinity)
            .overlay {
                if panelState.isPinned { HeaderDragArea().accessibilityHidden(true) }
            }

            Button(action: togglePin) {
                Image(systemName: panelState.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(panelState.isPinned ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 24)
                    .background(.primary.opacity(panelState.isPinned ? 0.10 : 0.035),
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(panelState.isPinned ? "Unpin panel" : "Pin panel")
            .accessibilityLabel(panelState.isPinned ? "Unpin panel" : "Pin panel")
        }
        .padding(.horizontal, 14)
        .frame(height: headerHeight)
        .overlay(alignment: .bottom) { PopoverHairline() }
    }

    @ViewBuilder
    private func connectedContent(focusCalibration: @escaping () -> Void) -> some View {
        let snapshot = store.snapshot
        if let state = snapshot?.state {
            ChargeHeroCard(state: state, battery: snapshot?.power?.battery, hasCalibration: actions.hasCalibration)
            ChargeLimitSliderView(actions: actions, state: state, battery: snapshot?.power?.battery)
            QuickActionsBar(actions: actions, state: state, focusCalibration: focusCalibration)
        } else {
            Label("Battery status is unavailable", systemImage: "battery.0percent")
                .font(.caption)
                .foregroundStyle(.secondary)
                .popoverSurface()
        }
        actionFeedback

        if let calibration = snapshot?.activeCalibration {
            CalibrationProgressCard(calibration: calibration, actions: actions,
                                    panelState: panelState, updatedAt: snapshot?.state?.updatedAt,
                                    isExpanded: $isCalibrationExpanded)
                .id("calibration")
        }

        PowerFlowView(power: snapshot?.power, state: snapshot?.state, panelState: panelState)
        EnergyConsumersSection(panelState: panelState)
        PopoverHairline()
        LiveMetricsFooter(actions: actions)
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(store.connection.diagnostic, systemImage: store.connection == .connecting
                  ? "arrow.clockwise" : "exclamationmark.triangle")
                .font(.system(size: 12, weight: .medium))
                .textSelection(.enabled)
                .lineLimit(6)
                .help(store.connection.diagnostic)
            Text(store.socketPath)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(store.socketPath)
            if store.connection != .connecting {
                Button("Retry", action: store.retry).controlSize(.small)
            }
        }
        .popoverSurface()
    }

    @ViewBuilder
    private var actionFeedback: some View {
        if let error = actions.actionError {
            FeedbackBanner(text: error, isError: true)
                .id(error)
        } else if let message = actions.actionMessage {
            FeedbackBanner(text: message, isError: false)
                .id(message)
        }
    }

    @ViewBuilder
    private var noticeOverlay: some View {
        if let notice = panelState.notice {
            FeedbackBanner(text: notice.message, isError: false) { panelState.notice = nil }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 14)
                .padding(.bottom, footerHeight + 7)
                .id(notice.id)
                .task {
                    do {
                        try await Task.sleep(for: .seconds(3))
                        if panelState.notice?.id == notice.id { panelState.notice = nil }
                    } catch {
                        return
                    }
                }
        }
    }
}

private struct FeedbackBanner: View {
    let text: String
    let isError: Bool
    var onDismiss: (() -> Void)?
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
                    onDismiss?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(2)
                }
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss message")
            }
            .font(.caption)
            .popoverSurface(verticalPadding: 6)
        }
    }
}

struct PopoverDisclosureButton<Trailing: View>: View {
    let title: String
    let symbol: String
    let isExpanded: Bool
    @ViewBuilder let trailing: () -> Trailing
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .fontWeight(.semibold)
                Spacer(minLength: 4)
                trailing()
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 8)
            }
            .font(.system(size: 11))
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

struct PopoverHairline: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle().fill(.primary.opacity(0.08))
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }
}

extension View {
    func popoverSurface(verticalPadding: CGFloat = 11) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return self.padding(.horizontal, 11)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.034), in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5).allowsHitTesting(false) }
    }
}

extension DaemonConnectionState {
    var badgeTitle: String {
        switch self {
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .daemonNotRunning: "Daemon unavailable"
        case .permissionDenied: "Permission denied"
        case .error: "Connection error"
        }
    }

    var diagnostic: String {
        switch self {
        case .connecting: "Waiting for the Brim daemon to respond."
        case .connected: ""
        case .daemonNotRunning: DaemonConnectionError.daemonNotRunning.localizedDescription
        case .permissionDenied: DaemonConnectionError.permissionDenied.localizedDescription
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
