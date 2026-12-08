import AppKit
import BrimCore
import SwiftUI

/// The dashboard's top banner: one wide card that answers “is this battery in good shape?”
/// in a single glance — health ring, capacity, cycles, current charge, and the live power split.
///
/// It replaces the old row of four equal grey tiles, which pushed the most interesting numbers
/// into the same visual weight as everything else.
struct DashboardHealthHero: View {
    let snapshot: TelemetrySnapshot?
    let strings: BrimL10n
    let temperatureUnit: TemperatureUnit
    let onGenerateShareCard: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var battery: PowerTelemetry.Battery? { snapshot?.power?.battery }
    private var calculations: PowerTelemetry.Calculations? { snapshot?.power?.calculations }
    private var adapter: PowerTelemetry.Adapter? { snapshot?.power?.adapter }
    private var state: TelemetryState? { snapshot?.state }

    private var health: Int? {
        calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil }
    }

    private var healthColor: Color {
        guard let health else { return .secondary }
        switch health {
        case 90...: return BrimPalette.charging(for: colorScheme)
        case 80..<90: return BrimPalette.sailing(for: colorScheme)
        case 65..<80: return BrimPalette.discharge(for: colorScheme)
        default: return BrimPalette.fault(for: colorScheme)
        }
    }

    private var verdict: String {
        guard let health else { return strings.t("No reading yet", "暂无读数") }
        switch health {
        case 90...: return strings.t("Excellent", "极佳")
        case 80..<90: return strings.t("Good", "良好")
        case 65..<80: return strings.t("Fair", "一般")
        default: return strings.t("Replace soon", "建议更换")
        }
    }

    private var verdictSentence: String {
        guard let health, let cycles = battery?.cycleCount else {
            return strings.t("Connect Brim to see how this battery is doing.",
                             "连接 Brim 后即可查看这块电池的状态。")
        }
        if let design = battery?.designCycleCount, design > 0 {
            let used = Double(cycles) / Double(design)
            if used < 0.2, health >= 90 {
                return strings.t("Barely used, and the pack is holding its capacity.",
                                 "循环很少，容量保持得很好。")
            }
            if used < 0.5, health >= 80 {
                return strings.t("Healthy wear for its age — keep the limit where it is.",
                                 "损耗在正常范围内，保持当前充电上限即可。")
            }
        }
        if health >= 80 {
            return strings.t("Healthy overall; the limit is doing its job.",
                             "整体健康，限充正在发挥作用。")
        }
        return strings.t("Capacity has dropped. A lower limit will slow further wear.",
                         "容量已有衰减，调低充电上限可减缓继续损耗。")
    }

    private var charge: Int? { state?.currentCharge ?? battery?.systemChargePercent }
    private var limit: Int? { state?.upperLimit }
    private var lowerLimit: Int? { state?.lowerLimit }
    private var showsSailing: Bool {
        guard let limit, let lowerLimit, state?.chargeControlMode != .native else { return false }
        return lowerLimit < limit
    }
    private var temperature: Double? { state?.batteryTemperatureC ?? battery?.temperatureC }

    private var capacityPair: String? {
        guard let maxCap = battery?.maxCapacity, let design = battery?.designCapacity,
              maxCap > 0, design > 0 else { return nil }
        return "\(maxCap.formatted()) / \(design.formatted()) mAh"
    }

    private var capacityFraction: Double? {
        guard let maxCap = battery?.maxCapacity, let design = battery?.designCapacity,
              maxCap > 0, design > 0 else { return nil }
        return min(1, Double(maxCap) / Double(design))
    }

    private var cycleFraction: Double? {
        guard let cycles = battery?.cycleCount, let design = battery?.designCycleCount,
              design > 0 else { return nil }
        return min(1, Double(cycles) / Double(design))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Label(strings.t("Battery Checkup", "电池健康体检"), systemImage: "heart.text.square")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(action: onGenerateShareCard) {
                    Label(strings.t("Create Report Card", "生成体检分享卡"),
                          systemImage: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                }
                .controlSize(.small)
                .brimAdaptiveGlassButton(active: false)
                .focusEffectDisabled()
                .disabled(snapshot?.power == nil)
                .help(strings.t("Generate a battery health card to share or keep",
                                "生成一张可保存或分享的电池体检图卡"))
            }

            HStack(alignment: .top, spacing: 18) {
                healthColumn
                Divider().overlay(Color.primary.opacity(0.10)).frame(height: 118)
                chargeColumn
                Divider().overlay(Color.primary.opacity(0.10)).frame(height: 118)
                powerColumn
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .brimGlassCard(cornerRadius: BrimGlass.dashboardCardCornerRadius,
                       horizontalPadding: 18, verticalPadding: 14)
    }

    // MARK: Health

    private var healthColumn: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                healthRing
                VStack(alignment: .leading, spacing: 3) {
                    Text(strings.t("Battery Health", "电池健康度"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verdict)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(healthColor)
                    Text(verdictSentence)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if let capacityPair, let capacityFraction {
                meter(label: strings.t("Full / Design Capacity", "满充 / 设计容量"),
                      value: capacityPair,
                      fraction: capacityFraction,
                      tint: healthColor)
            }
            if let cycles = battery?.cycleCount, let cycleFraction {
                let design = battery?.designCycleCount
                let value = design.map { "\(cycles.formatted()) / \($0.formatted())" }
                    ?? cycles.formatted()
                meter(label: strings.t("Cycle Life", "循环寿命"),
                      value: value,
                      fraction: cycleFraction,
                      tint: .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var healthRing: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 6)
            Circle()
                .trim(from: 0, to: Double(health ?? 0) / 100)
                .stroke(healthColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : BrimMotion.morph, value: health)
            VStack(spacing: -1) {
                Text(health.map { "\($0)" } ?? "—")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text("%")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 68, height: 68)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t("Battery health", "电池健康度"))
        .accessibilityValue(health.map { "\($0)%" } ?? strings.t("Unavailable", "不可用"))
    }

    private func meter(label: String, value: String, fraction: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(value)
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.9))
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(BrimGlass.insetFill(for: colorScheme))
                    Capsule()
                        .fill(tint.opacity(0.75))
                        .frame(width: max(3, geometry.size.width * fraction))
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: Charge & thermal

    private var chargeColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t("Current Charge", "当前电量"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .center, spacing: 6) {
                Text(charge.map { "\($0)%" } ?? "—")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize()
                    .brimNumericDigits()
                if let limit, limit < 100 {
                    Text(showsSailing ? (lowerLimit.map { "\($0)–\(limit)%" } ?? "\(limit)%") : "\(limit)%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(BrimPalette.sailing(for: colorScheme))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(BrimPalette.sailing(for: colorScheme).opacity(0.14), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            if let temperature, temperature > 0 {
                let threshold = state?.config?.heatProtectionThresholdC ?? 35
                Label(temperatureUnit.format(temperature),
                      systemImage: temperature >= threshold ? "thermometer.high" : "thermometer.medium")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(temperature >= threshold
                        ? BrimPalette.fault(for: colorScheme)
                        : .secondary)
                    .help(strings.t("Heat protection threshold \(Int(threshold.rounded()))°C",
                                     "高温保护阈值 \(Int(threshold.rounded()))°C"))
            }
            if let modeTitle {
                Text(modeTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(width: 104, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var modeTitle: String? {
        guard let state else { return nil }
        return state.presentation(
            battery: battery,
            hasCalibration: snapshot?.activeCalibration != nil,
            strings: strings
        ).title
    }

    // MARK: Power split

    private var powerColumn: some View {
        let rate = adapter?.ratedWatts
        let system = calculations?.systemPower ?? 0
        let charging = max(0, calculations?.batteryPower ?? 0)
        let budget = rate.map(Double.init) ?? max(system + charging, 1)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(strings.t("Power Split", "实时功率分配"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(rate.map { "\($0)W" } ?? strings.t("AC", "电源"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            splitRow(strings.t("System", "系统"), watts: system, budget: budget,
                     tint: BrimPalette.sailing(for: colorScheme))
            splitRow(strings.t("Charging", "充电"), watts: charging, budget: budget,
                     tint: BrimPalette.charging(for: colorScheme))
            splitRow(strings.t("Headroom", "余量"), watts: max(0, budget - system - charging),
                     budget: budget, tint: .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func splitRow(_ label: String, watts: Double, budget: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(watts.formatted(.number.precision(.fractionLength(1)))) W")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.9))
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(BrimGlass.insetFill(for: colorScheme))
                    Capsule()
                        .fill(tint.opacity(0.75))
                        .frame(width: max(2, geometry.size.width * min(1, watts / max(budget, 1))))
                }
            }
            .frame(height: 3.5)
        }
    }
}
