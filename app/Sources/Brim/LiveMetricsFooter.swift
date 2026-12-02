import BrimCore
import SwiftUI

struct LiveMetricsFooter: View {
    let actions: PopoverActions
    let preferences: AppPreferences
    @State private var isExpanded = false

    private var strings: BrimL10n { preferences.strings }
    private var telemetry: TelemetrySnapshot? { actions.store.snapshot }
    private var lowPower: LowPowerStatus? { telemetry?.state?.lowPowerMode ?? actions.store.lowPowerStatus }
    private var battery: PowerTelemetry.Battery? { telemetry?.power?.battery }
    private var health: PowerTelemetry.Calculations? { telemetry?.power?.calculations }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PopoverDisclosureButton(
                    title: strings.t("Battery Specifications", "电池规格"),
                    symbol: "waveform.path.ecg",
                    isExpanded: isExpanded,
                    strings: strings
                ) {
                    if !isExpanded, let maxHealth = health?.healthByMaxCapacity, maxHealth > 0 {
                        Text("\(maxHealth)%")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } action: {
                    withAnimation(.easeOut(duration: 0.16)) { isExpanded.toggle() }
                }

                if !preferences.showPowerModeInPopover, let lowPower, lowPower.supported {
                    Button {
                        actions.clearFeedback()
                        Task { await actions.store.setLowPowerMode(enabled: !lowPower.active) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: lowPower.active ? "leaf.fill" : "leaf")
                                .font(.system(size: 10, weight: .semibold))
                            Text(strings.t("Low Power", "低电量"))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(lowPower.active ? Color(red: 0.96, green: 0.72, blue: 0.16) : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            lowPower.active
                                ? Color(red: 0.96, green: 0.72, blue: 0.16).opacity(0.16)
                                : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    lowPower.active
                                        ? Color(red: 0.96, green: 0.72, blue: 0.16).opacity(0.35)
                                        : Color.primary.opacity(0.08),
                                    lineWidth: 0.5
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(actions.isBusy)
                    .accessibilityLabel(strings.dashboard.lowPowerMode)
                    .accessibilityValue(lowPower.active ? strings.t("On", "开启") : strings.t("Off", "关闭"))
                    .help(lowPower.active ? strings.actions.disableLowPowerMode : strings.actions.enableLowPowerMode)
                }
            }

            if isExpanded {
                BrimHairline()
                VStack(spacing: 6) {
                    metricRow(strings.dashboard.cycleCount, battery.map { $0.cycleCount.formatted() } ?? "—")
                    metricRow(strings.dashboard.health, healthSummary)
                        .help(nominalHealthTooltip)
                    if let capacityText {
                        metricRow(strings.t("Capacity", "电池容量"), capacityText)
                    }
                    metricRow(strings.t("Voltage & Current", "电压与电流"), electricalReading)
                    if let temp = telemetry?.state?.batteryTemperatureC ?? battery?.temperatureC, temp > 0 {
                        metricRow(strings.dashboard.temperature, preferences.temperatureUnit.format(temp))
                    }
                }
            }
        }
        .brimGlassCard(horizontalPadding: 13, verticalPadding: 10)
    }

    private var healthSummary: String {
        guard let maxH = health?.healthByMaxCapacity, maxH > 0 else { return "—" }
        if let nomH = health?.healthByNominalCapacity, nomH > 0, nomH != maxH {
            return "\(maxH)% (\(strings.t("Nom", "标称")) \(nomH)%)"
        }
        return "\(maxH)%"
    }

    private var nominalHealthTooltip: String {
        if let nominal = health?.healthByNominalCapacity, nominal > 0 {
            return strings.t("Nominal battery health: \(nominal)%", "标称电池健康度：\(nominal)%")
        }
        return strings.t("Nominal battery health is unavailable", "标称电池健康度不可用")
    }

    private var capacityText: String? {
        guard let maxCap = battery?.maxCapacity, let designCap = battery?.designCapacity,
              maxCap > 0, designCap > 0 else { return nil }
        if let voltage = battery?.voltage, voltage > 0 {
            let maxWh = (Double(maxCap) * voltage / 1000.0).formatted(.number.precision(.fractionLength(1)))
            return "\(maxCap.formatted()) / \(designCap.formatted()) mAh · \(maxWh) Wh"
        }
        return "\(maxCap.formatted()) / \(designCap.formatted()) mAh"
    }

    private var electricalReading: String {
        let voltage = battery?.voltage.map { "\($0.formatted(.number.precision(.fractionLength(2)))) V" }
        let amperage = battery?.amperage.map { "\($0.formatted(.number.precision(.fractionLength(2)))) A" }
        let readings = [voltage, amperage].compactMap { $0 }
        return readings.isEmpty ? "—" : readings.joined(separator: " · ")
    }

    private func metricRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}
