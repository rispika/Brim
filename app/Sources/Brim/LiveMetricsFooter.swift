import BrimCore
import Foundation
import SwiftUI

struct LiveMetricsFooter: View {
    let actions: PopoverActions
    let preferences: AppPreferences
    @State private var isExpanded: Bool
    @State private var showsTechnicalDetail: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(actions: PopoverActions, preferences: AppPreferences,
         isExpanded: Bool = false, showsTechnicalDetail: Bool = false) {
        self.actions = actions
        self.preferences = preferences
        _isExpanded = State(initialValue: isExpanded)
        _showsTechnicalDetail = State(initialValue: showsTechnicalDetail)
    }

    private var strings: BrimL10n { preferences.strings }
    private var telemetry: TelemetrySnapshot? { actions.store.snapshot }
    private var lowPower: LowPowerStatus? { telemetry?.state?.lowPowerMode ?? actions.store.lowPowerStatus }
    private var battery: PowerTelemetry.Battery? { telemetry?.power?.battery }
    private var adapter: PowerTelemetry.Adapter? { telemetry?.power?.adapter }
    private var calc: PowerTelemetry.Calculations? { telemetry?.power?.calculations }
    private var health: PopoverBatteryHealth { PopoverBatteryHealth(power: telemetry?.power, strings: strings) }
    private var thermalState: ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PopoverDisclosureButton(
                title: strings.sections.specifications,
                symbol: "waveform.path.ecg",
                isExpanded: isExpanded,
                strings: strings
            ) {
                if !isExpanded, let summary = collapsedSummary {
                    Text(summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            } action: {
                let next = !isExpanded
                withAnimation(reduceMotion ? nil : BrimMotion.disclosure(expanding: next)) {
                    isExpanded = next
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 5.5) {
                    BrimHairline()
                    metricRow(strings.dashboard.health, health.summary)
                        .help(health.explanation)
                    if let capacityText {
                        metricRow(strings.t("Capacity", "满充 / 设计容量"), capacityText)
                    }
                    metricRow(strings.t("Cycle Life", "循环次数"), cycleSummary)
                    if let cellText {
                        let imbalanced = (battery?.cellImbalanceMV ?? 0) >= 30
                        metricRow(
                            strings.t("Cell Balance", "电芯压差"),
                            cellText,
                            valueColor: imbalanced ? BrimPalette.discharge(for: colorScheme) : .primary
                        )
                    }
                    if let ra = battery?.internalResistanceMOhm, ra > 0 {
                        metricRow(
                            strings.t("Internal Resistance", "内阻"),
                            "\(ra) mΩ",
                            valueColor: ra >= 120 ? BrimPalette.discharge(for: colorScheme) : .primary
                        )
                    }
                    if let thermalText {
                        metricRow(
                            strings.t("Temperature", "温度"),
                            thermalText,
                            valueColor: thermalState == .nominal ? .primary : thermalState.brimColor
                        )
                    }

                    technicalDisclosureButton
                    if showsTechnicalDetail {
                        VStack(spacing: 5.5) {
                            metricRow(strings.t("Voltage & Current", "电压与电流"), electricalReading)
                            if let energyText {
                                metricRow(strings.t("Stored Energy", "电池能量"), energyText)
                            }
                            if let pdText {
                                metricRow(strings.t("USB-C PD Profile", "USB-C PD 档位"), pdText)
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
                            if let chargeControlMode {
                                metricRow(strings.t("Charge Backend", "充电后端"), chargeControlMode)
                            }
                        }
                        .padding(.top, 4)
                        .popoverDisclosureTransition(reduceMotion: reduceMotion)
                    }
                }
                .popoverDisclosureTransition(reduceMotion: reduceMotion)
            }
        }
        .brimGlassCard(horizontalPadding: 12, verticalPadding: 8)
    }

    private var technicalDisclosureButton: some View {
        Button {
            let next = !showsTechnicalDetail
            withAnimation(reduceMotion ? nil : BrimMotion.disclosure(expanding: next)) {
                showsTechnicalDetail = next
            }
        } label: {
            HStack {
                Text(strings.t("More hardware readings", "更多硬件读数"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                PopoverDisclosureChevron(isExpanded: showsTechnicalDetail)
            }
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityValue(showsTechnicalDetail ? strings.t("Expanded", "已展开") : strings.t("Collapsed", "已折叠"))
    }

    private var collapsedSummary: String? {
        if let cycles = battery?.cycleCount {
            let count = strings.t("\(cycles) cycles", "\(cycles) 次循环")
            if let imbalance = battery?.cellImbalanceMV {
                return "\(count) · Δ \(imbalance) mV"
            }
            return count
        }
        var parts: [String] = []
        if let reading = health.capacityText {
            parts.append(strings.t("Health \(reading)", "健康度 \(reading)"))
        }
        if let temp = telemetry?.state?.batteryTemperatureC ?? battery?.temperatureC, temp > 0 {
            parts.append(preferences.temperatureUnit.format(temp))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var chargeControlMode: String? {
        guard let mode = telemetry?.state?.chargeControlMode else { return nil }
        return mode.daemonLabel(strings: strings)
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

struct PopoverBatteryHealth {
    let power: PowerTelemetry?
    let strings: BrimL10n

    private var measuredTenths: Double? {
        guard let maximum = power?.battery.maxCapacity, maximum > 0,
              let design = power?.battery.designCapacity, design > 0 else { return nil }
        return (Double(maximum) * 1_000 / Double(design)).rounded()
    }

    var capacityText: String? {
        if let measuredTenths { return percent(tenths: measuredTenths) }
        if let health = power?.calculations.healthByMaxCapacity, health > 0 { return "\(health)%" }
        return nil
    }

    var summary: String {
        guard let capacityText else { return "—" }
        guard let measuredTenths, measuredTenths < 1_000 else { return capacityText }
        // Round capacity once, then derive the displayed wear from that same reading.
        let wear = percent(tenths: 1_000 - measuredTenths)
        return strings.t("\(capacityText) · Wear \(wear)", "\(capacityText) · 损耗 \(wear)")
    }

    var explanation: String {
        if let nominal = power?.calculations.healthByNominalCapacity, nominal > 0 {
            return strings.t("Actual full-charge capacity vs. design capacity. macOS System Settings reports \(nominal)%.",
                             "按实测满充容量与设计容量计算。macOS 系统设置显示为 \(nominal)%。")
        }
        return strings.t("Actual full-charge capacity vs. design capacity.", "按实测满充容量与设计容量计算。")
    }

    private func percent(tenths: Double) -> String {
        "\((tenths / 10).formatted(.number.precision(.fractionLength(1)).locale(strings.locale)))%"
    }
}
