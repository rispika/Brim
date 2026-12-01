import BrimCore
import SwiftUI

struct LiveMetricsFooter: View {
    let actions: PopoverActions
    @State private var isExpanded = false

    private var telemetry: TelemetrySnapshot? { actions.store.snapshot }
    private var lowPower: LowPowerStatus? { telemetry?.state?.lowPowerMode }
    private var battery: PowerTelemetry.Battery? { telemetry?.power?.battery }
    private var health: PowerTelemetry.Calculations? { telemetry?.power?.calculations }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                PopoverDisclosureButton(title: "Battery Metrics", symbol: "waveform.path",
                                        isExpanded: isExpanded) { EmptyView() } action: { isExpanded.toggle() }
                if let lowPower, lowPower.supported {
                    Button {
                        actions.clearFeedback()
                        Task { await actions.store.setLowPowerMode(enabled: !lowPower.active) }
                    } label: {
                        Label("Low Power", systemImage: lowPower.active ? "leaf.fill" : "leaf")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(lowPower.active ? Color.accentColor : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(lowPower.active ? Color.accentColor.opacity(0.12) : .primary.opacity(0.055),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(actions.isBusy)
                    .accessibilityLabel("Low Power Mode")
                    .accessibilityValue(lowPower.active ? "On" : "Off")
                    .help(lowPower.active ? "Turn Low Power Mode off" : "Turn Low Power Mode on")
                }
            }
            if isExpanded {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    metric("Cycle Count", battery.map { $0.cycleCount.formatted() } ?? "—")
                    metric("Battery Health", health.flatMap { $0.healthByMaxCapacity > 0 ? "\($0.healthByMaxCapacity)%" : nil } ?? "—")
                        .help(nominalHealth)
                    metric("Voltage & Amperage", electricalReading)
                }
                .padding(.leading, 22)
                .padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 2)
    }

    private var nominalHealth: String {
        if let nominal = health?.healthByNominalCapacity, nominal > 0 {
            return "Nominal battery health: \(nominal)%"
        }
        return "Nominal battery health is unavailable"
    }

    private var electricalReading: String {
        let voltage = battery?.voltage.map { "\($0.formatted(.number.precision(.fractionLength(1)))) V" }
        let amperage = battery?.amperage.map { "\($0.formatted(.number.precision(.fractionLength(2)))) A" }
        let readings = [voltage, amperage].compactMap { $0 }
        return readings.isEmpty ? "—" : readings.joined(separator: " · ")
    }

    private func metric(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing)
        }
        .font(.caption)
    }
}

struct PopoverUtilityFooter: View {
    let connection: DaemonConnectionState
    let version: String?
    let openDashboard: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: openDashboard) {
                Label("Dashboard", systemImage: "chart.xyaxis.line")
            }
            .help("Open Dashboard")
            Button(action: openSettings) {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Open Settings")
            Spacer(minLength: 4)
            Text(status)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
                .help(connection.badgeTitle)
                .accessibilityLabel(version.map { "Daemon \($0), \(connection.badgeTitle)" } ?? connection.badgeTitle)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 14)
    }

    private var status: String {
        if connection == .connected, let version, !version.isEmpty { return "Daemon \(version)" }
        return connection.badgeTitle
    }
}
