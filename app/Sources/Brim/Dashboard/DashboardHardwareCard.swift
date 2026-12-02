import AppKit
import BrimCore
import SwiftUI

struct DashboardHardwareCard: View {
    let snapshot: TelemetrySnapshot?
    let lowPowerStatus: LowPowerStatus?
    let strings: BrimL10n
    @State private var copyConfirmation: UUID?

    private var reportTitle: String { strings.t("Brim Battery Health Report", "Brim 电池健康报告") }
    private var batteryTitle: String { strings.t("Battery", "电池") }
    private var adapterTitle: String { strings.t("Power Adapter", "电源适配器") }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(strings.t("Hardware Profile", "硬件规格"))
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

            HStack(alignment: .top, spacing: 24) {
                batterySpecs.frame(maxWidth: .infinity, alignment: .leading)
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 0.6)
                powerSpecs.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .brimGlassCard(horizontalPadding: 16, verticalPadding: 14)
        .task(id: copyConfirmation) {
            guard copyConfirmation != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(1500))
                copyConfirmation = nil
            } catch {
                // A new copy or closing the Dashboard cancels the old confirmation.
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

        return [
            (strings.t("Design Capacity", "设计容量"), DashboardValue.capacity(battery?.designCapacity)),
            (strings.t("Full Charge Capacity", "满充容量"), DashboardValue.capacity(battery?.maxCapacity)),
            (strings.t("Nominal Capacity", "标称容量"), DashboardValue.capacity(battery?.nominalChargeCapacity)),
            (strings.t("Raw Current Capacity", "原始当前容量"), DashboardValue.capacity(battery?.rawCurrentCapacity)),
            (strings.t("Voltage", "电压"), DashboardValue.reading(battery?.voltage, unit: "V", digits: 2)),
            (strings.t("Amperage", "电流"), DashboardValue.reading(battery?.amperage, unit: "A", digits: 2)),
            (strings.dashboard.cycleCount, DashboardValue.number(battery?.cycleCount)),
            (strings.t("Health (Max)", "健康度（最大）"), DashboardValue.percent(maxHealth)),
            (strings.t("Health (Nominal)", "健康度（标称）"), DashboardValue.percent(calculations?.healthByNominalCapacity)),
        ]
    }

    private var adapterReadings: [(String, String)] {
        let adapter = snapshot?.power?.adapter
        let isConnected = adapter?.externalConnected ?? snapshot?.state?.pluggedIn
        let adapterType = if adapter?.isWireless == true {
            strings.t("Wireless", "无线")
        } else if isConnected == true || adapter?.name != nil {
            strings.t("Wired", "有线")
        } else {
            DashboardValue.unavailable
        }
        return [
            (strings.t("Adapter Name", "适配器名称"), adapter?.name ?? DashboardValue.unavailable),
            (strings.t("Adapter Type", "连接类型"), adapterType),
            (strings.t("Rated Power", "额定功率"), adapter?.ratedWatts.map { "\($0.formatted()) W" } ?? DashboardValue.unavailable),
            (strings.t("Rated Voltage", "额定电压"), DashboardValue.reading(adapter?.ratedVoltage, unit: "V", digits: 2)),
            (strings.t("Rated Amperage", "额定电流"), DashboardValue.reading(adapter?.ratedAmperage, unit: "A", digits: 2)),
            (strings.t("Input Voltage", "输入电压"), DashboardValue.reading(adapter?.inputVoltage, unit: "V", digits: 2)),
            (strings.t("Input Amperage", "输入电流"), DashboardValue.reading(adapter?.inputAmperage, unit: "A", digits: 2)),
        ]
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
        let sections = [
            (batteryTitle, batteryReadings),
            (adapterTitle, [(strings.t("Connection", "连接状态"), source)] + adapterReadings),
        ]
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
