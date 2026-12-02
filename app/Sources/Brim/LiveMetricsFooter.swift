import BrimCore
import Foundation
import SwiftUI

struct LiveMetricsFooter: View {
    let actions: PopoverActions
    let preferences: AppPreferences
    @State private var isExpanded = false

    private var strings: BrimL10n { preferences.strings }
    private var telemetry: TelemetrySnapshot? { actions.store.snapshot }
    private var lowPower: LowPowerStatus? { telemetry?.state?.lowPowerMode ?? actions.store.lowPowerStatus }
    private var battery: PowerTelemetry.Battery? { telemetry?.power?.battery }
    private var adapter: PowerTelemetry.Adapter? { telemetry?.power?.adapter }
    private var calc: PowerTelemetry.Calculations? { telemetry?.power?.calculations }
    private var thermalState: ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PopoverDisclosureButton(
                    title: strings.t("Battery & Power Diagnostics", "电池与电源检测"),
                    symbol: "waveform.path.ecg",
                    isExpanded: isExpanded,
                    strings: strings
                ) {
                    if !isExpanded, let summary = collapsedSummary {
                        Text(summary)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } action: {
                    isExpanded.toggle()
                }

                if !preferences.showPowerModeInPopover, let lowPower, lowPower.supported {
                    Button {
                        actions.clearFeedback()
                        Task { await actions.store.setLowPowerMode(enabled: !lowPower.active) }
                    } label: {
                        Label(strings.t("Low Power", "低电量"), systemImage: lowPower.active ? "leaf.fill" : "leaf")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .controlSize(.mini)
                    .brimAdaptiveGlassButton(active: lowPower.active, tint: .orange)
                    .focusEffectDisabled()
                    .disabled(actions.isBusy)
                    .accessibilityLabel(strings.dashboard.lowPowerMode)
                    .accessibilityValue(lowPower.active ? strings.t("On", "开启") : strings.t("Off", "关闭"))
                    .help(lowPower.active ? strings.actions.disableLowPowerMode : strings.actions.enableLowPowerMode)
                }
            }

            if isExpanded {
                BrimHairline()
                VStack(spacing: 5.5) {
                    metricRow(strings.t("Battery Health", "电池健康"), healthSummary)
                        .help(nominalHealthTooltip)
                    metricRow(strings.t("Cycle Life", "循环寿命"), cycleSummary)
                    if let capacityText {
                        metricRow(strings.t("Capacity", "电池容量"), capacityText)
                    }
                    if let energyText {
                        metricRow(strings.t("Stored Energy", "电池能量"), energyText)
                    }
                    metricRow(strings.t("Voltage & Current", "电压与电流"), electricalReading)
                    if let cellText {
                        let imbalanced = (battery?.cellImbalanceMV ?? 0) >= 30
                        metricRow(
                            strings.t("Cell Balance", "电芯平衡"),
                            cellText,
                            valueColor: imbalanced ? .orange : .primary
                        )
                    }
                    if let ra = battery?.internalResistanceMOhm, ra > 0 {
                        metricRow(
                            strings.t("Internal Resistance", "电芯内阻"),
                            "\(ra) mΩ",
                            valueColor: ra >= 120 ? .orange : .primary
                        )
                    }
                    if let thermalText {
                        metricRow(
                            strings.t("Temp & Thermal", "温度与热状态"),
                            thermalText,
                            valueColor: thermalState == .nominal ? .primary : thermalState.brimColor
                        )
                    }
                    if let pdText {
                        metricRow(strings.t("USB-C PD Profile", "PD 供电协议"), pdText)
                    }
                    if let efficiencyText {
                        metricRow(strings.t("Power Efficiency", "供电转换效率"), efficiencyText)
                    }
                    if let dailySocText {
                        metricRow(strings.t("Today's Range", "今日电量区间"), dailySocText)
                    }
                    if let hardwareIdentity {
                        metricRow(strings.t("Gauge & Maker", "电量计 / 电芯"), hardwareIdentity)
                    }
                    if let fault = hardwareCheck {
                        metricRow(strings.t("Hardware Check", "硬件自检"), fault.text, valueColor: fault.color)
                    }
                }
            }
        }
        .brimGlassCard(horizontalPadding: 13, verticalPadding: 9)
    }

    private var collapsedSummary: String? {
        var parts: [String] = []
        if let maxHealth = calc?.healthByMaxCapacity, maxHealth > 0 {
            parts.append("\(maxHealth)%")
        }
        if let delta = battery?.cellImbalanceMV, (battery?.cellCount ?? 0) >= 2 {
            parts.append("Δ\(delta)mV")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var healthSummary: String {
        guard let maxH = calc?.healthByMaxCapacity, maxH > 0 else { return "—" }
        var pieces = ["\(maxH)%"]
        if let nomH = calc?.healthByNominalCapacity, nomH > 0, nomH != maxH {
            pieces.append("\(strings.t("Nom", "标称")) \(nomH)%")
        }
        if let wear = calc?.wearPercent, wear > 0 {
            pieces.append("\(strings.t("Wear", "损耗")) \(wear.formatted(.number.precision(.fractionLength(1))))%")
        }
        return pieces.joined(separator: " · ")
    }

    private var nominalHealthTooltip: String {
        if let nominal = calc?.healthByNominalCapacity, nominal > 0 {
            return strings.t("Nominal battery health: \(nominal)%", "标称电池健康度：\(nominal)%")
        }
        return strings.t("Nominal battery health is unavailable", "标称电池健康度不可用")
    }

    private var cycleSummary: String {
        guard let cycles = battery?.cycleCount else { return "—" }
        if let design = battery?.designCycleCount, design > 0 {
            let pct = (calc?.cycleUsagePercent ?? (Double(cycles) / Double(design) * 100))
                .formatted(.number.precision(.fractionLength(1)))
            return "\(cycles.formatted()) / \(design.formatted()) (\(pct)%)"
        }
        return cycles.formatted()
    }

    private var capacityText: String? {
        guard let maxCap = battery?.maxCapacity, let designCap = battery?.designCapacity,
              maxCap > 0, designCap > 0 else { return nil }
        return "\(maxCap.formatted()) / \(designCap.formatted()) mAh"
    }

    private var energyText: String? {
        if let cur = calc?.currentEnergyWh, let maxWh = calc?.maxEnergyWh, cur > 0, maxWh > 0 {
            return "\(cur.formatted(.number.precision(.fractionLength(1)))) / \(maxWh.formatted(.number.precision(.fractionLength(1)))) Wh"
        }
        guard let maxCap = battery?.maxCapacity, let voltage = battery?.voltage, maxCap > 0, voltage > 0 else {
            return nil
        }
        let maxWh = (Double(maxCap) * voltage / 1000.0).formatted(.number.precision(.fractionLength(1)))
        return "\(maxWh) Wh"
    }

    private var electricalReading: String {
        let voltage = battery?.voltage.map { "\($0.formatted(.number.precision(.fractionLength(2)))) V" }
        let amperage = battery?.amperage.map { "\($0.formatted(.number.precision(.fractionLength(2)))) A" }
        let readings = [voltage, amperage].compactMap { $0 }
        return readings.isEmpty ? "—" : readings.joined(separator: " · ")
    }

    private var cellText: String? {
        guard let cells = battery?.cellVoltagesMV, !cells.isEmpty else { return nil }
        let voltages = cells.map { (Double($0) / 1000.0).formatted(.number.precision(.fractionLength(3))) }
            .joined(separator: " / ")
        if let imbalance = battery?.cellImbalanceMV, cells.count >= 2 {
            return "\(voltages) V (Δ \(imbalance) mV)"
        }
        return "\(voltages) V"
    }

    private var thermalText: String? {
        let temp = telemetry?.state?.batteryTemperatureC ?? battery?.temperatureC
        let stateLabel = thermalState.brimLabel(strings)
        if let temp, temp > 0 {
            return "\(preferences.temperatureUnit.format(temp)) · \(stateLabel)"
        }
        return stateLabel
    }

    private var pdText: String? {
        guard let adapter, adapter.externalConnected == true || (adapter.ratedWatts ?? 0) > 0 else { return nil }
        var parts: [String] = []
        if let v = adapter.ratedVoltage, v > 0, let a = adapter.ratedAmperage, a > 0 {
            parts.append("\(v.formatted(.number.precision(.fractionLength(0...1))))V·\(a.formatted(.number.precision(.fractionLength(2))))A")
        }
        if let w = adapter.ratedWatts, w > 0 {
            parts.append("\(w)W")
        }
        if let active = adapter.activePDIndex, let profiles = adapter.pdProfiles, !profiles.isEmpty {
            parts.append("\(strings.t("PDO", "档位")) \(active)/\(profiles.count)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var efficiencyText: String? {
        guard let eff = calc?.adapterEfficiencyPercent, eff > 0 else { return nil }
        if let loss = calc?.efficiencyLossW {
            return "\(eff.formatted(.number.precision(.fractionLength(1))))% (\(strings.t("Loss", "损耗")) \(loss.formatted(.number.precision(.fractionLength(2)))) W)"
        }
        return "\(eff.formatted(.number.precision(.fractionLength(1))))%"
    }

    private var dailySocText: String? {
        guard let lo = battery?.dailyMinSoc, let hi = battery?.dailyMaxSoc, lo > 0, hi > 0 else { return nil }
        return "\(lo)% – \(hi)%"
    }

    private var hardwareIdentity: String? {
        let items = [battery?.deviceName, battery?.manufacturer].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return items.isEmpty ? nil : items.joined(separator: " · ")
    }

    private var hardwareCheck: (text: String, color: Color)? {
        guard battery != nil else { return nil }
        let pf = battery?.permanentFailureStatus ?? 0
        let disc = battery?.cellDisconnectCount ?? 0
        if pf == 0 && disc == 0 {
            return (strings.t("Healthy (0 faults)", "正常（0 故障 / 0 断开）"), .green)
        }
        return (strings.t("Alert (PF \(pf) · Disc \(disc))", "异常（故障 \(pf) · 断开 \(disc)）"), .red)
    }

    private func metricRow(_ label: String, _ value: String, valueColor: Color = .primary) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.80)
        }
    }
}
