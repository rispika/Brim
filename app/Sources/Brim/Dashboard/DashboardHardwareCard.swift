import AppKit
import BrimCore
import Foundation
import SwiftUI

struct DashboardHardwareCard: View {
    let snapshot: TelemetrySnapshot?
    let lowPowerStatus: LowPowerStatus?
    let strings: BrimL10n
    var showsLiveQuadrantSections: Bool = true
    @State private var copyConfirmation: UUID?

    private var reportTitle: String { strings.t("Brim Battery Health Report", "Brim 电池健康报告") }
    private var batteryTitle: String { strings.t("Battery", "电池") }
    private var adapterTitle: String { strings.t("Power Adapter", "电源适配器") }
    private var lifetimeTitle: String { strings.t("Lifetime Forensics", "全生命周期统计") }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(strings.t("Hardware & Cell Diagnostics", "硬件与电芯深度检测"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                BrimChromeIconButton(
                    symbol: copyConfirmation == nil ? "doc.on.doc" : "checkmark",
                    help: copyConfirmation == nil
                        ? strings.t("Copy Health Report", "复制健康报告")
                        : strings.t("Health Report Copied", "健康报告已复制"),
                    size: 24,
                    action: copyHealthReport
                )
                .disabled(snapshot?.power == nil)
            }

            if showsLiveQuadrantSections, let cells = snapshot?.power?.battery.cellVoltagesMV, !cells.isEmpty {
                cellBalanceSection(cells: cells)
                BrimHairline()
            }

            if showsLiveQuadrantSections, let profiles = snapshot?.power?.adapter.pdProfiles, !profiles.isEmpty {
                pdProfilesSection(profiles: profiles)
                BrimHairline()
            }

            HStack(alignment: .top, spacing: 36) {
                batterySpecs.frame(maxWidth: .infinity, alignment: .leading)
                powerSpecs.frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 0.6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            if !lifetimeReadings.isEmpty {
                BrimHairline()
                lifetimeSection
            }
        }
        .brimGlassCard(cornerRadius: 18, horizontalPadding: 16, verticalPadding: 14)
        .task(id: copyConfirmation) {
            guard copyConfirmation != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(1500))
                copyConfirmation = nil
            } catch {
                // Cancelled on re-copy or close.
            }
        }
    }

    private func cellBalanceSection(cells: [Int]) -> some View {
        let battery = snapshot?.power?.battery
        let imbalance = battery?.cellImbalanceMV ?? 0
        let ra = battery?.internalResistanceMOhm ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                sectionHeading(strings.t("Cell Voltage Balance", "电芯电压均衡"))
                Spacer()
                if cells.count >= 2 {
                    Text("Δ \(imbalance) mV")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(imbalance >= 30 ? Color.orange : Color.green)
                }
                if ra > 0 {
                    Text("\(strings.t("Resistance", "内阻")) \(ra) mΩ")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            BrimGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { index, mv in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(strings.t("Cell \(index + 1)", "电芯 \(index + 1)"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("\((Double(mv) / 1000.0).formatted(.number.precision(.fractionLength(3)))) V")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        .brimGlassCard(cornerRadius: 12, horizontalPadding: 11, verticalPadding: 8)
                    }
                }
            }
        }
    }

    private func pdProfilesSection(profiles: [PDProfile]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionHeading(strings.t("USB-C PD Negotiated Profiles", "USB-C PD 供电档位"))
                Spacer()
                if let active = snapshot?.power?.adapter.activePDIndex, active > 0 {
                    Text("\(strings.t("Active PDO", "当前档位")) #\(active)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            BrimGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(profiles) { profile in
                        let isActive = profile.active == true
                        VStack(spacing: 2) {
                            Text("\(profile.watts)W")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            Text("\(profile.voltageV.formatted(.number.precision(.fractionLength(0...1))))V · \(profile.maxCurrentA.formatted(.number.precision(.fractionLength(2))))A")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(isActive ? Color.white.opacity(0.9) : .secondary)
                        }
                        .monospacedDigit()
                        .foregroundStyle(isActive ? Color.white : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background {
                            if isActive {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.85))
                            } else {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            }
                        }
                    }
                }
            }
        }
    }

    private var lifetimeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading(lifetimeTitle)
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 24, alignment: .top),
                    GridItem(.flexible(), spacing: 24, alignment: .top),
                ],
                spacing: 6
            ) {
                ForEach(lifetimeReadings, id: \.0) { title, value in
                    specRow(title, value)
                }
            }
        }
    }

    private var batterySpecs: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading(batteryTitle)
            specRows(batteryReadings)
        }
    }

    private var batteryReadings: [(String, String)] {
        let battery = snapshot?.power?.battery
        let calculations = snapshot?.power?.calculations
        let maxHealth = calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil }
        let thermalState = ProcessInfo.processInfo.thermalState

        var rows: [(String, String)] = [
            (strings.t("Design Capacity", "设计容量"), DashboardValue.capacity(battery?.designCapacity)),
            (strings.t("Full Charge Capacity", "满充容量"), DashboardValue.capacity(battery?.maxCapacity)),
            (strings.t("Nominal Capacity", "标称容量"), DashboardValue.capacity(battery?.nominalChargeCapacity)),
            (strings.t("Raw Current Capacity", "原始当前容量"), DashboardValue.capacity(battery?.rawCurrentCapacity)),
            (strings.t("Stored Energy", "当前 / 满充能量"), energySummary),
            (strings.t("Voltage", "电池电压"), DashboardValue.reading(battery?.voltage, unit: "V", digits: 2)),
            (strings.t("Amperage", "电池电流"), DashboardValue.reading(battery?.amperage, unit: "A", digits: 2)),
            (strings.t("Cycle Life", "循环寿命"), cycleLifeSummary),
            (strings.t("Health (Max)", "健康度（最大）"), DashboardValue.percent(maxHealth)),
            (strings.t("Health (Nominal)", "健康度（标称）"), DashboardValue.percent(calculations?.healthByNominalCapacity)),
            (strings.t("Thermal Pressure", "系统热压力"), thermalState.brimLabel(strings)),
        ]
        if let wear = calculations?.wearPercent, wear > 0 {
            rows.append((strings.t("Battery Wear", "容量损耗"), "\(wear.formatted(.number.precision(.fractionLength(1))))%"))
        }
        if let device = battery?.deviceName, !device.isEmpty {
            rows.append((strings.t("Fuel Gauge", "电量计芯片"), device))
        }
        if let maker = battery?.manufacturer, !maker.isEmpty {
            rows.append((strings.t("Cell Manufacturer", "电芯制造商"), maker))
        }
        if let serial = battery?.serial, !serial.isEmpty {
            rows.append((strings.t("Serial Number", "电池序列号"), serial))
        }
        if let battery {
            let pf = battery.permanentFailureStatus ?? 0
            let disc = battery.cellDisconnectCount ?? 0
            let status = pf == 0 && disc == 0
                ? strings.t("Normal (0 faults)", "正常（0 故障 / 0 断开）")
                : strings.t("PF \(pf) · Disconnects \(disc)", "故障 \(pf) · 断开 \(disc)")
            rows.append((strings.t("Hardware Self-Check", "硬件自检"), status))
        }
        return rows
    }

    private var energySummary: String {
        let calc = snapshot?.power?.calculations
        if let cur = calc?.currentEnergyWh, let maxWh = calc?.maxEnergyWh, cur > 0, maxWh > 0 {
            return "\(cur.formatted(.number.precision(.fractionLength(1)))) / \(maxWh.formatted(.number.precision(.fractionLength(1)))) Wh"
        }
        return DashboardValue.unavailable
    }

    private var cycleLifeSummary: String {
        guard let cycles = snapshot?.power?.battery.cycleCount else { return DashboardValue.unavailable }
        if let design = snapshot?.power?.battery.designCycleCount, design > 0 {
            let pct = (snapshot?.power?.calculations.cycleUsagePercent ?? (Double(cycles) / Double(design) * 100))
                .formatted(.number.precision(.fractionLength(1)))
            return "\(cycles.formatted()) / \(design.formatted()) (\(pct)%)"
        }
        return cycles.formatted()
    }

    private var adapterReadings: [(String, String)] {
        let adapter = snapshot?.power?.adapter
        let calc = snapshot?.power?.calculations
        let isConnected = adapter?.externalConnected ?? snapshot?.state?.pluggedIn
        let adapterType = if adapter?.isWireless == true {
            strings.t("Wireless", "无线")
        } else if isConnected == true || adapter?.name != nil {
            strings.t("Wired", "有线")
        } else {
            DashboardValue.unavailable
        }
        var rows: [(String, String)] = [
            (strings.t("Adapter Name", "适配器名称"),
             dashboardAdapterName(adapter?.name, strings: strings) ?? DashboardValue.unavailable),
            (strings.t("Adapter Type", "连接类型"), adapterType),
            (strings.t("Rated Power", "额定功率"), adapter?.ratedWatts.map { "\($0.formatted()) W" } ?? DashboardValue.unavailable),
            (strings.t("Rated Voltage", "额定电压"), DashboardValue.reading(adapter?.ratedVoltage, unit: "V", digits: 2)),
            (strings.t("Rated Amperage", "额定电流"), DashboardValue.reading(adapter?.ratedAmperage, unit: "A", digits: 2)),
            (strings.t("Input Voltage", "输入电压"), DashboardValue.reading(adapter?.inputVoltage, unit: "V", digits: 2)),
            (strings.t("Input Amperage", "输入电流"), DashboardValue.reading(adapter?.inputAmperage, unit: "A", digits: 2)),
        ]
        if let eff = calc?.adapterEfficiencyPercent, eff > 0 {
            let loss = calc?.efficiencyLossW.map { " (\($0.formatted(.number.precision(.fractionLength(2)))) W)" } ?? ""
            rows.append((strings.t("Conversion Efficiency", "转换效率"), "\(eff.formatted(.number.precision(.fractionLength(1))))%\(loss)"))
        }
        if let pmu = adapter?.pmuConfiguredMA, pmu > 0 {
            rows.append((strings.t("PMU Current Limit", "PMU 电流上限"), "\(pmu.formatted()) mA"))
        }
        if let targetV = snapshot?.power?.battery.chargingTargetVoltageV, targetV > 0 {
            rows.append((strings.t("Target Cell Voltage", "目标单节电压"), "\(targetV.formatted(.number.precision(.fractionLength(3)))) V"))
        }
        return rows
    }

    private var lifetimeReadings: [(String, String)] {
        guard let battery = snapshot?.power?.battery else { return [] }
        var rows: [(String, String)] = []
        if let mins = battery.lifetimeOperatingMinutes, mins > 0 {
            let hours = mins / 60
            let days = Double(hours) / 24.0
            rows.append((
                strings.t("Total Operating Time", "累计通电时长"),
                strings.t("\(hours.formatted()) h (\(days.formatted(.number.precision(.fractionLength(1)))) d)",
                          "\(hours.formatted()) 小时（\(days.formatted(.number.precision(.fractionLength(1)))) 天）")
            ))
        }
        if let minT = battery.lifetimeMinTempC, let maxT = battery.lifetimeMaxTempC, maxT > 0 {
            let avg = battery.lifetimeAvgTempC.map { " · \(strings.t("Avg", "均")) \($0.formatted(.number.precision(.fractionLength(1))))°C" } ?? ""
            rows.append((
                strings.t("Lifetime Temp Range", "历史温度极值"),
                "\(Int(minT.rounded()))°C – \(Int(maxT.rounded()))°C\(avg)"
            ))
        }
        if let minV = battery.lifetimeMinPackVoltageV, let maxV = battery.lifetimeMaxPackVoltageV, maxV > 0 {
            rows.append((
                strings.t("Lifetime Pack Voltage", "历史电压极值"),
                "\(minV.formatted(.number.precision(.fractionLength(2)))) – \(maxV.formatted(.number.precision(.fractionLength(2)))) V"
            ))
        }
        if let chg = battery.lifetimeMaxChargeCurrentA, let dis = battery.lifetimeMaxDischargeCurrentA,
           chg > 0 || dis > 0
        {
            rows.append((
                strings.t("Peak Charge / Discharge", "峰值充 / 放电流"),
                "+\(chg.formatted(.number.precision(.fractionLength(2)))) A / −\(dis.formatted(.number.precision(.fractionLength(2)))) A"
            ))
        }
        if let lo = battery.dailyMinSoc, let hi = battery.dailyMaxSoc, lo > 0, hi > 0 {
            rows.append((strings.t("Today's SoC Range", "今日电量波动"), "\(lo)% – \(hi)%"))
        }
        if let reserve = battery.packReserveMAh, reserve > 0 {
            rows.append((strings.t("Pack Reserve", "保留缓冲容量"), "\(reserve.formatted()) mAh"))
        }
        if let throttled = battery.timeChargingThermallyLimitedSec, throttled > 0 {
            rows.append((strings.t("Thermal Throttling", "温控限流累计"), "\(throttled) s"))
        }
        return rows
    }

    private var powerSpecs: some View {
        let features = supportedFeatures
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeading(strings.t("Power & Control", "电源与控制"))
            specRows(adapterReadings + [(strings.t("Control Backend", "控制后端"), backend)])

            if !features.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionHeading(strings.t("Capabilities", "已启用能力"))
                        .padding(.top, 4)
                    Text(features.joined(separator: "  ·  "))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func specRows(_ readings: [(String, String)]) -> some View {
        VStack(spacing: 6) {
            ForEach(readings, id: \.0) { title, value in
                specRow(title, value)
            }
        }
    }

    private func copyHealthReport() {
        guard let power = snapshot?.power else { return }
        let connected = snapshot?.state?.pluggedIn ?? power.adapter.externalConnected
        let source = switch connected {
        case true?: strings.t("Connected", "已连接")
        case false?: strings.t("Disconnected", "未连接")
        case nil: DashboardValue.unavailable
        }
        var sections: [(String, [(String, String)])] = [
            (batteryTitle, batteryReadings),
            (adapterTitle, [(strings.t("Connection", "连接状态"), source)] + adapterReadings),
        ]
        if !lifetimeReadings.isEmpty {
            sections.append((lifetimeTitle, lifetimeReadings))
        }
        let paragraphs = sections.map { title, readings in
            ([title] + readings.map { "\($0.0)  \($0.1)" }).joined(separator: "\n")
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(([reportTitle] + paragraphs).joined(separator: "\n\n"), forType: .string) {
            copyConfirmation = UUID()
        }
    }

    private var backend: String {
        switch snapshot?.state?.chargeControlMode {
        case .legacy: strings.t("Legacy", "旧版")
        case .firmware: strings.t("Firmware", "固件")
        case .native: strings.t("Native", "原生")
        case .adapter: strings.t("Adapter", "适配器")
        case .unsupported: strings.t("Unsupported", "不支持")
        case .unknown: strings.status.unknown
        case nil: DashboardValue.unavailable
        }
    }

    private var supportedFeatures: [String] {
        let capabilities = snapshot?.state?.capabilities
        let lowPower = lowPowerStatus ?? snapshot?.state?.lowPowerMode
        return [
            (capabilities?.magSafeLED, strings.t("MagSafe LED", "MagSafe 指示灯")),
            (capabilities?.adapterControl, strings.t("Adapter Control", "适配器控制")),
            (capabilities?.sleepHooks, strings.t("Sleep Hooks", "睡眠钩子")),
            (capabilities?.calibration, strings.t("Calibration", "电池校准")),
            (lowPower?.supported, strings.dashboard.lowPowerMode),
        ].compactMap { supported, name in supported == true ? name : nil }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func specRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(.system(size: 12))
    }
}
