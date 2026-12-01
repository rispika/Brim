import BrimCore
import SwiftUI

struct DashboardHardwareCard: View {
    let snapshot: TelemetrySnapshot?
    let lowPowerStatus: LowPowerStatus?
    let strings: BrimL10n

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(strings.t("Hardware Profile", "硬件概况"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            HStack(alignment: .top, spacing: 20) {
                batterySpecs.frame(maxWidth: .infinity, alignment: .leading)
                powerSpecs.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
    }

    private var batterySpecs: some View {
        let battery = snapshot?.power?.battery
        let calculations = snapshot?.power?.calculations
        let maxHealth = calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil }

        return VStack(alignment: .leading, spacing: 8) {
            sectionHeading(strings.t("Battery Specs", "电池规格"))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                spec(strings.t("Design Capacity", "设计容量"), DashboardValue.capacity(battery?.designCapacity))
                spec(strings.t("Full Charge Capacity", "满充容量"), DashboardValue.capacity(battery?.maxCapacity))
                spec(strings.t("Nominal Capacity", "标称容量"), DashboardValue.capacity(battery?.nominalChargeCapacity))
                spec(strings.t("Raw Current Capacity", "原始当前容量"), DashboardValue.capacity(battery?.rawCurrentCapacity))
                spec(strings.t("Voltage", "电压"), DashboardValue.reading(battery?.voltage, unit: "V", digits: 2))
                spec(strings.t("Amperage", "电流"), DashboardValue.reading(battery?.amperage, unit: "A", digits: 2))
                spec(strings.dashboard.cycleCount, DashboardValue.number(battery?.cycleCount))
                spec(strings.t("Health (Max)", "健康度（最大容量）"), DashboardValue.percent(maxHealth))
                spec(strings.t("Health (Nominal)", "健康度（标称容量）"),
                     DashboardValue.percent(calculations?.healthByNominalCapacity))
            }
        }
    }

    private var powerSpecs: some View {
        let adapter = snapshot?.power?.adapter
        let isConnected = adapter?.externalConnected ?? snapshot?.state?.pluggedIn
        let adapterType = if adapter?.isWireless == true {
            strings.t("Wireless", "无线")
        } else if isConnected == true || adapter?.name != nil {
            strings.t("Wired", "有线")
        } else {
            DashboardValue.unavailable
        }
        let features = supportedFeatures

        return VStack(alignment: .leading, spacing: 8) {
            sectionHeading(strings.t("Power & Control Specs", "电源与控制规格"))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                spec(strings.t("Adapter Name", "适配器名称"), adapter?.name ?? DashboardValue.unavailable)
                spec(strings.t("Adapter Type", "适配器类型"), adapterType)
                spec(strings.t("Rated Power", "额定功率"), adapter?.ratedWatts.map { "\($0.formatted()) W" } ?? DashboardValue.unavailable)
                spec(strings.t("Rated Voltage", "额定电压"), DashboardValue.reading(adapter?.ratedVoltage, unit: "V", digits: 2))
                spec(strings.t("Rated Amperage", "额定电流"), DashboardValue.reading(adapter?.ratedAmperage, unit: "A", digits: 2))
                spec(strings.t("Input Voltage", "输入电压"), DashboardValue.reading(adapter?.inputVoltage, unit: "V", digits: 2))
                spec(strings.t("Input Amperage", "输入电流"), DashboardValue.reading(adapter?.inputAmperage, unit: "A", digits: 2))
                spec(strings.t("Charge Control Backend", "充电控制后端"), backend)
            }

            if !features.isEmpty {
                sectionHeading(strings.t("Supported Features", "支持的功能"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 114, maximum: 160), spacing: 6, alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    ForEach(features, id: \.self) { feature in
                        Text(feature)
                            .font(.caption)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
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
        Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
    }

    private func spec(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value).monospacedDigit()
                .multilineTextAlignment(.trailing)
                .gridColumnAlignment(.trailing)
        }
        .font(.callout)
    }
}
