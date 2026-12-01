import AppKit
import BrimCore
import SwiftUI

struct PopoverRootView: View {
    let store: BrimStore
    let panelState: PanelState
    let togglePin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if store.connection == .connected {
                connectedContent
            } else {
                diagnostics
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 9) {
            HStack(spacing: 9) {
                Text("Brim")
                    .font(.system(size: 20, weight: .semibold))
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle().fill(badgeColor).frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(store.connection.badgeTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.primary.opacity(0.055), in: Capsule())
            }
            .frame(height: 26)
            .overlay {
                if panelState.isPinned { HeaderDragArea().accessibilityHidden(true) }
            }

            Button(action: togglePin) {
                Image(systemName: panelState.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .background(.primary.opacity(panelState.isPinned ? 0.12 : 0.055), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(panelState.isPinned ? "Unpin panel" : "Pin panel")
            .accessibilityLabel(panelState.isPinned ? "Unpin panel" : "Pin panel")
        }
    }

    private var badgeColor: Color {
        switch store.connection {
        case .connected: .green
        case .connecting: .secondary
        case .daemonNotRunning, .permissionDenied: .orange
        case .error: .red
        }
    }

    private var connectedContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let state = store.snapshot?.state {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.currentCharge.map { "\($0)%" } ?? "—")
                                .font(.system(size: 37, weight: .medium).monospacedDigit())
                                .accessibilityLabel(state.currentCharge.map { "\($0) percent battery" } ?? "Battery percentage unavailable")
                            Label(state.powerStatus, systemImage: state.pluggedIn == true ? "powerplug" : "battery.50percent")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(state.chargeControlMode.rawValue.capitalized)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 5))
                            .accessibilityLabel("Charge control: \(state.chargeControlMode.rawValue)")
                    }
                    limitControl(state)
                }
                .panelCard()
            } else {
                Label("Battery status is unavailable.", systemImage: "battery.0percent")
                    .foregroundStyle(.secondary)
                    .panelCard()
            }
            powerReadout
            if let error = store.actionError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .help(error)
            }
        }
    }

    private func limitControl(_ state: TelemetryState) -> some View {
        let limits = store.availableLimits
        let limit = store.pendingLimit ?? state.upperLimit
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Charge Limit")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(limit)%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if limits.count > 1 {
                let selectedIndex = limits.indices.min { lhs, rhs in
                    abs(Double(limits[lhs]) - Double(limit)) < abs(Double(limits[rhs]) - Double(limit))
                } ?? 0
                Slider(value: Binding(
                    get: { Double(selectedIndex) },
                    set: { store.scheduleLimit(limits[Int($0)]) }
                ), in: 0...Double(limits.count - 1), step: 1) {
                    Text("Charge Limit")
                }
                .labelsHidden()
                .accessibilityValue("\(limit) percent")
                .disabled(store.isToppingUp)
            } else if !state.capabilities.chargingControl {
                Text("Charge control is unavailable on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var powerReadout: some View {
        let power = store.snapshot?.power?.calculations
        return HStack(spacing: 10) {
            powerValue("AC", power?.acPower)
            Divider().frame(height: 26)
            powerValue("System", power?.systemPower)
            Divider().frame(height: 26)
            powerValue("Battery", power?.batteryPower)
        }
        .panelCard()
    }

    private func powerValue(_ title: String, _ watts: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(watts.map { "\($0.formatted(.number.precision(.fractionLength(1)))) W" } ?? "—")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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
            if store.connection == .connecting {
                ProgressView().controlSize(.small)
            } else {
                Button("Retry", action: store.retry)
                    .controlSize(.small)
            }
        }
        .panelCard()
    }
}

private extension View {
    func panelCard() -> some View {
        self.padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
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

extension TelemetryState {
    var powerStatus: String {
        if charging == true { return "Charging" }
        switch pluggedIn {
        case true?: return "Plugged in"
        case false?: return "On battery"
        case nil: return "Power source unavailable"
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
