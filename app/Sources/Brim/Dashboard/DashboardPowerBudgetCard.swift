import BrimCore
import SwiftUI

struct DashboardPowerBudgetCard: View {
    let power: PowerTelemetry
    let state: TelemetryState?
    let strings: BrimL10n

    private let systemColor = Color(red: 0.30, green: 0.64, blue: 0.98)
    private let chargingColor = Color(red: 0.20, green: 0.82, blue: 0.52)
    private let headroomColor = Color.primary.opacity(0.12)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var onAdapter: Bool {
        (state?.pluggedIn ?? power.adapter.externalConnected) == true && state?.adapterEnabled != false
    }
    private var chargeWatts: Double { max(0, power.calculations.batteryPower) }
    private var dischargeWatts: Double { max(0, -power.calculations.batteryPower) }
    private var adapterToSystemWatts: Double { max(0, power.calculations.systemPower - dischargeWatts) }
    private var capacity: Double? {
        guard let watts = power.adapter.ratedWatts, watts > 0 else { return nil }
        return Double(watts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(strings.t("Power Budget", "功率预算"), systemImage: onAdapter ? "powerplug" : "battery.50percent")
                    .font(.system(size: 13.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(sourceDetail)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if onAdapter {
                if let capacity {
                    budgetBar(capacity: capacity)
                }
                HStack(alignment: .top, spacing: 20) {
                    metric(strings.t("System Draw", "系统功耗"), value: watts(adapterToSystemWatts), color: systemColor)
                        .help(strings.t("Power supplied by the adapter to the system.", "适配器向系统提供的功率。"))
                    if chargeWatts > 0 {
                        metric(strings.t("Battery Charge", "电池充电功率"), value: watts(chargeWatts), color: chargingColor)
                    }
                    if let capacity {
                        metric(strings.t("Adapter Headroom", "适配器剩余功率"),
                               value: watts(max(0, capacity - adapterToSystemWatts - chargeWatts)), color: headroomColor)
                    }
                }
            } else {
                BrimHairline()
                HStack(spacing: 20) {
                    metric(strings.t("Battery Draw", "电池放电功率"), value: watts(dischargeWatts))
                    metric(strings.t("Estimated Runtime Left", "预计剩余续航"), value: remainingRuntime)
                }
            }
        }
        .monospacedDigit()
        .brimGlassCard(cornerRadius: 18, horizontalPadding: 16, verticalPadding: 12)
    }

    private var sourceDetail: String {
        guard onAdapter else { return strings.t("On Battery", "使用电池") }
        let name = power.adapter.name.flatMap { $0.isEmpty ? nil : $0 }
            ?? strings.t("AC Adapter", "电源适配器")
        guard let rating = power.adapter.ratedWatts, rating > 0 else { return name }
        return "\(rating.formatted()) W · \(name)"
    }

    private var remainingRuntime: String {
        guard let minutes = power.battery.timeRemainingMinutes, minutes > 0 else { return DashboardValue.unavailable }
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
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: system)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: battery)
        }
        .frame(height: 7)
        .background(headroomColor)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func metric(_ title: String, value: String, color: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let color {
                Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
            }
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .fontWeight(.medium)
                .multilineTextAlignment(.trailing)
                .brimNumericTransition(value, reduceMotion: reduceMotion)
        }
        .font(.system(size: 11.5))
        .accessibilityElement(children: .combine)
    }

    private func watts(_ value: Double) -> String { DashboardValue.reading(value, unit: "W") }
}
