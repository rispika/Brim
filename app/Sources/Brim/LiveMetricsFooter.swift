import BrimCore
import SwiftUI

struct LiveMetricsFooter: View {
    let actions: PopoverActions
    let strings: BrimL10n
    @State private var isExpanded = false

    private var telemetry: TelemetrySnapshot? { actions.store.snapshot }
    private var lowPower: LowPowerStatus? { telemetry?.state?.lowPowerMode }
    private var battery: PowerTelemetry.Battery? { telemetry?.power?.battery }
    private var health: PowerTelemetry.Calculations? { telemetry?.power?.calculations }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                PopoverDisclosureButton(title: strings.t("Battery Metrics", "电池指标"), symbol: "waveform.path",
                                        isExpanded: isExpanded, strings: strings) {
                    EmptyView()
                } action: {
                    isExpanded.toggle()
                }
                if let lowPower, lowPower.supported {
                    Button {
                        actions.clearFeedback()
                        Task { await actions.store.setLowPowerMode(enabled: !lowPower.active) }
                    } label: {
                        Label(strings.t("Low Power", "低电量"), systemImage: lowPower.active ? "leaf.fill" : "leaf")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(lowPower.active ? Color.accentColor : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(lowPower.active ? Color.accentColor.opacity(0.12) : .primary.opacity(0.055),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(actions.isBusy)
                    .accessibilityLabel(strings.dashboard.lowPowerMode)
                    .accessibilityValue(lowPower.active ? strings.t("On", "开启") : strings.t("Off", "关闭"))
                    .help(lowPower.active ? strings.actions.disableLowPowerMode : strings.actions.enableLowPowerMode)
                }
            }
            if isExpanded {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    metric(strings.dashboard.cycleCount, battery.map { $0.cycleCount.formatted() } ?? "—")
                    metric(strings.dashboard.health, health.flatMap { $0.healthByMaxCapacity > 0 ? "\($0.healthByMaxCapacity)%" : nil } ?? "—")
                        .help(nominalHealth)
                    metric(strings.t("Voltage & Amperage", "电压与电流"), electricalReading)
                }
                .padding(.leading, 22)
                .padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 2)
    }

    private var nominalHealth: String {
        if let nominal = health?.healthByNominalCapacity, nominal > 0 {
            return strings.t("Nominal battery health: \(nominal)%", "标称电池健康度：\(nominal)%")
        }
        return strings.t("Nominal battery health is unavailable", "标称电池健康度不可用")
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
    let strings: BrimL10n
    let openDashboard: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: openDashboard) {
                Label(strings.dashboardTitle, systemImage: "chart.xyaxis.line")
            }
            .help(strings.t("Open Dashboard", "打开仪表盘"))
            Button(action: openSettings) {
                Label(strings.settingsTitle, systemImage: "gearshape")
            }
            .help(strings.t("Open Settings", "打开设置"))
            Spacer(minLength: 4)
            Text(status)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
                .help(connection.badgeTitle(strings))
                .accessibilityLabel(accessibilityStatus)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 14)
    }

    private var status: String {
        if connection == .connected, let version, !version.isEmpty {
            return strings.t("Daemon \(version)", "守护进程 \(version)")
        }
        return connection.badgeTitle(strings)
    }

    private var accessibilityStatus: String {
        let badge = connection.badgeTitle(strings)
        return status == badge ? badge : strings.t("\(status), \(badge)", "\(status)，\(badge)")
    }
}
