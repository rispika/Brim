import BrimCore
import SwiftUI

/// Compact power readout embedded in the dashboard health banner.
struct DashboardPowerBudgetCard: View {
    let power: PowerTelemetry?
    let state: TelemetryState?
    let strings: BrimL10n

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var systemColor: Color { BrimPalette.sailing(for: colorScheme) }
    private var chargingColor: Color { BrimPalette.charging(for: colorScheme) }
    private var headroomColor: Color { Color.primary.opacity(0.18) }

    private var onAdapter: Bool {
        (state?.pluggedIn ?? power?.adapter.externalConnected) == true && state?.adapterEnabled != false
    }
    private var chargeWatts: Double { max(0, power?.calculations.batteryPower ?? 0) }
    private var dischargeWatts: Double { max(0, -(power?.calculations.batteryPower ?? 0)) }
    private var adapterToSystemWatts: Double { max(0, (power?.calculations.systemPower ?? 0) - dischargeWatts) }
    private var capacity: Double? {
        guard let watts = power?.adapter.ratedWatts, watts > 0 else { return nil }
        return Double(watts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if onAdapter {
                heading(strings.t("Power Split", "实时功率分配"))
                Text(sourceDetail)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .help(sourceDetail)

                if let capacity {
                    budgetBar(capacity: capacity)
                }
                let headroom = capacity.map { max(0, $0 - adapterToSystemWatts - chargeWatts) }
                metric(strings.t("System", "系统"), value: watts(power.map { _ in adapterToSystemWatts }), color: systemColor)
                    .help(strings.t("Power supplied by the adapter to the system.", "适配器向系统提供的功率。"))
                metric(strings.t("Charging", "充电"), value: watts(power.map { _ in chargeWatts }), color: chargingColor)
                metric(strings.t("Headroom", "余量"), value: watts(headroom), color: headroomColor)
            } else if power != nil || state?.pluggedIn == false || state?.adapterEnabled == false {
                heading(strings.t("On Battery", "使用电池"))
                batteryMetric(strings.t("Battery Draw", "电池放电功率"), value: watts(power.map { _ in dischargeWatts }))
                batteryMetric(strings.t("Estimated Runtime Left", "预计剩余续航"), value: remainingRuntime)
            } else {
                heading(strings.t("Power", "电源"))
                Text(DashboardValue.unavailable)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sourceDetail: String {
        let name = dashboardAdapterName(power?.adapter.name, strings: strings)
            ?? strings.t("AC Adapter", "电源适配器")
        guard let rating = power?.adapter.ratedWatts, rating > 0 else { return name }
        return "\(rating.formatted(.number.locale(strings.locale))) W · \(name)"
    }

    private var remainingRuntime: String {
        guard let minutes = power?.battery.timeRemainingMinutes, minutes > 0 else { return DashboardValue.unavailable }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return strings.t("\(remainder)m", "\(remainder) 分钟") }
        if remainder == 0 { return strings.t("\(hours)h", "\(hours) 小时") }
        return strings.t("\(hours)h \(remainder)m", "\(hours) 小时 \(remainder) 分钟")
    }

    private func budgetBar(capacity: Double) -> some View {
        GeometryReader { geometry in
            let system = min(adapterToSystemWatts / capacity, 1)
            let battery = min(chargeWatts / capacity, 1 - system)
            HStack(spacing: 0) {
                Rectangle().fill(systemColor).frame(width: geometry.size.width * system)
                Rectangle().fill(chargingColor).frame(width: geometry.size.width * battery)
            }
            .animation(reduceMotion ? nil : BrimMotion.morph, value: system)
            .animation(reduceMotion ? nil : BrimMotion.morph, value: battery)
        }
        .frame(height: 6)
        .background(headroomColor)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private func metric(_ title: String, value: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5, height: 5).accessibilityHidden(true)
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .fontWeight(.semibold)
                .fixedSize()
                .brimNumericTransition(value, reduceMotion: reduceMotion)
        }
        .font(.system(size: 10.5))
        .accessibilityElement(children: .combine)
    }

    private func batteryMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .brimNumericTransition(value, reduceMotion: reduceMotion)
        }
        .accessibilityElement(children: .combine)
    }

    private func watts(_ value: Double?) -> String { DashboardValue.reading(value, unit: "W") }
}

func dashboardAdapterName(_ rawName: String?, strings: BrimL10n) -> String? {
    guard let name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
    return name.lowercased() == "pd charger" ? strings.t("USB-C PD", "USB-C PD") : name
}
