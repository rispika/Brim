import BrimCore
import SwiftUI

struct ChargeHeroCard: View {
    let actions: PopoverActions
    let state: TelemetryState
    let power: PowerTelemetry?
    let hasCalibration: Bool
    let preferences: AppPreferences
    let isPopoverOpen: Bool
    @State private var hardwareOverride: Bool?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var battery: PowerTelemetry.Battery? { power?.battery }
    private var strings: BrimL10n { preferences.strings }
    private var status: (title: String, symbol: String, color: Color) {
        state.presentation(battery: battery, hasCalibration: hasCalibration, strings: strings)
    }
    private var systemCharge: Int? { state.currentCharge ?? battery?.systemChargePercent }
    private var rawCharge: Double? { battery?.rawChargePercent }
    private var hardwareVisible: Bool { (hardwareOverride ?? preferences.preferHardwareCharge) && rawCharge != nil }

    private var chargeText: String {
        if hardwareVisible, let rawCharge {
            return "\(rawCharge.formatted(.number.precision(.fractionLength(1))))%"
        }
        return systemCharge.map { "\($0)%" } ?? "—"
    }

    private var statusMode: BrimStatusMode {
        state.displayStatusMode(battery: battery, hasCalibration: hasCalibration)
    }

    private var statusExplanation: String {
        state.plainStatusExplanation(power: power, hasCalibration: hasCalibration, strings: strings)
    }

    private var statusNotice: String? {
        switch statusMode {
        case .heatProtection:
            return strings.t("Charging paused until the battery cools.", "电池冷却后将恢复充电。")
        case .calibrating:
            return strings.t("Rechecking battery charge readings.", "正在校准电池电量读数。")
        case .topUp:
            return strings.t("The \(state.upperLimit)% limit resumes after this charge.", "本次充电结束后恢复 \(state.upperLimit)% 上限。")
        case .autoDischarging:
            return strings.t("Discharging down to \(state.upperLimit)%.", "正在放电至 \(state.upperLimit)%。")
        case .discharging:
            return strings.t("Adapter power is paused.", "已暂停适配器供电。")
        default:
            return state.chargeControlPaused
                ? strings.t("Charge limit is temporarily paused.", "充电上限已临时暂停。")
                : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            statusHeader

            if let statusNotice {
                Text(statusNotice)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .help(statusExplanation)
            }

            ChargeLimitSliderView(
                actions: actions,
                state: state,
                battery: battery,
                strings: strings
            )
        }
        .brimGlassCard(horizontalPadding: 12, verticalPadding: 11, elevated: true)
        .onChange(of: isPopoverOpen) { _, isOpen in
            if !isOpen { hardwareOverride = nil }
        }
        .onChange(of: preferences.preferHardwareCharge) { hardwareOverride = nil }
    }

    private var statusHeader: some View {
        HStack(alignment: .top, spacing: 10) {
            chargeReading
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(status.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .help(statusExplanation)

                microTelemetry
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(minHeight: 44)
    }

    private var microTelemetry: some View {
        let items = metadataItems
        var line = AttributedString()
        for (index, item) in items.enumerated() {
            if index > 0 { line += AttributedString(" · ") }
            var reading = AttributedString(item.text)
            reading.foregroundColor = item.color ?? .secondary
            line += reading
        }
        return Text(line)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .accessibilityLabel(items.map(\.accessibilityLabel).joined(separator: strings.t(", ", "，")))
    }

    private var chargeReading: some View {
        Button {
            hardwareOverride = !hardwareVisible
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(chargeText)
                    .font(BrimText.hero())
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : BrimMotion.numeric, value: chargeText)
                Text(hardwareVisible
                     ? strings.t("Hardware charge", "硬件电量")
                     : strings.t("Current Charge", "当前电量"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .fixedSize()
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(rawCharge == nil)
        .help(
            rawCharge == nil
                ? strings.t("Hardware charge is unavailable", "硬件电量不可用")
                : strings.t("Click to switch between macOS and hardware charge", "点击切换 macOS 与硬件原始电量")
        )
        .accessibilityLabel(
            hardwareVisible
                ? strings.t("Hardware charge", "硬件电量")
                : strings.t("macOS charge", "macOS 电量")
        )
        .accessibilityValue(chargeText)
    }

    private struct MetadataItem {
        let text: String
        let accessibilityLabel: String
        var color: Color? = nil
    }
    private var metadataItems: [MetadataItem] {
        var items: [MetadataItem] = []
        if let watts = power?.adapter.ratedWatts, watts > 0 {
            let reading = "\(watts)W"
            items.append(MetadataItem(
                text: strings.t("\(reading) adapter · \(healthLabel)", "\(reading) 适配器供电 · \(healthLabel)"),
                accessibilityLabel: strings.t("\(reading) adapter power, \(healthText)",
                                               "\(reading) 适配器供电，\(healthText)")
            ))
        } else {
            items.append(MetadataItem(text: healthLabel,
                                      accessibilityLabel: strings.t("Battery health \(healthLabel)",
                                                                     "电池健康度 \(healthLabel)")))
        }
        if let temperature = state.batteryTemperatureC ?? battery?.temperatureC, temperature > 0 {
            let threshold = state.config?.heatProtectionThresholdC ?? 35
            let isHot = state.heatProtectionActive == true || statusMode == .heatProtection || temperature >= threshold
            let reading = preferences.temperatureUnit.format(temperature)
            items.append(MetadataItem(
                text: reading,
                accessibilityLabel: strings.t("Battery temperature \(reading)", "电池温度 \(reading)"),
                color: isHot ? BrimPalette.fault(for: colorScheme)
                    : temperature > 33 ? BrimPalette.discharge(for: colorScheme) : .secondary
            ))
        }
        return items
    }

    /// Health, labelled: "健康度 97%" rather than a bare "97%" nobody can decode.
    private var healthLabel: String {
        healthText.contains("%") && !healthText.contains(" ")
            ? strings.t("Health \(healthText)", "健康度 \(healthText)")
            : healthText
    }

    /// Battery health as a single short token, or the charging time remaining when health is
    /// unavailable; the hero card never shows a bare “—” with no explanation.
    private var healthText: String {
        if let reading = PopoverBatteryHealth(power: power, strings: strings).capacityText { return reading }
        if let minutes = battery?.timeRemainingMinutes, minutes > 0 {
            return (battery?.charging ?? state.charging) == true
                ? strings.t("~" + compactDuration(minutes: minutes) + " to full",
                            "约 " + compactDuration(minutes: minutes) + " 充满")
                : strings.t(compactDuration(minutes: minutes) + " left",
                            "剩余 " + compactDuration(minutes: minutes))
        }
        return strings.t("Health unavailable", "健康度不可用")
    }

    private func compactDuration(minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return strings.t("\(remainder)m", "\(remainder)分") }
        if remainder == 0 { return strings.t("\(hours)h", "\(hours)时") }
        return strings.t("\(hours)h \(remainder)m", "\(hours)时\(remainder)分")
    }
}

extension TelemetryState {
    /// Only true during an explicit timed pause (not when the user raises the limit to 100%).
    var chargeControlPaused: Bool { config?.disableUntil != nil }

    func presentation(battery: PowerTelemetry.Battery?, hasCalibration: Bool, strings: BrimL10n)
        -> (title: String, symbol: String, color: Color)
    {
        let mode = displayStatusMode(battery: battery, hasCalibration: hasCalibration)
        let title = strings.statusTitle(mode, native: chargeControlMode == .native)
        return switch mode {
        case .charging: (title, "bolt.fill", .green)
        case .holding: (title, "powerplug.fill", .green)
        case .sailing: (title, "wind", .blue)
        case .topUp: (title, "arrow.up.circle.fill", .green)
        case .autoDischarging, .discharging: (title, "arrow.down.circle.fill", .orange)
        case .heatProtection: (title, "thermometer.high", .red)
        case .calibrating: (title, "gauge.with.dots.needle.67percent", .blue)
        case .onBattery: (title, "battery.50percent", .secondary)
        case .disabled:
            if chargeControlPaused {
                (strings.t("Paused", "已暂停"), "pause.circle", .secondary)
            } else if upperLimit >= 100 {
                (strings.t("No Limit", "无上限"), "bolt.circle", .green)
            } else {
                (strings.t("Off", "未启用"), "minus.circle", .secondary)
            }
        case .unknown:
            if pluggedIn == true { (strings.status.pluggedIn, "powerplug", .secondary) }
            else { (strings.status.powerSourceUnavailable, "battery.0percent", .secondary) }
        }
    }

    func displayStatusMode(battery: PowerTelemetry.Battery?, hasCalibration: Bool) -> BrimStatusMode {
        if let statusMode, statusMode != .unknown {
            // Legacy daemons reported "disabled" even while actively charging to 100%.
            if statusMode == .disabled, !chargeControlPaused, (battery?.charging ?? charging) == true {
                return .charging
            }
            return statusMode
        }
        if hasCalibration { return .calibrating }
        if heatProtectionActive == true { return .heatProtection }
        if chargeControlPaused { return .disabled }
        if config?.chargeOnceTarget == 100 { return .topUp }
        if autoDischargeActive == true { return .autoDischarging }
        if pluggedIn == false { return .onBattery }
        if pluggedIn == true, adapterEnabled == false { return .discharging }
        if (battery?.charging ?? charging) == true { return .charging }
        if pluggedIn == true, capabilities.chargingControl {
            if upperLimit >= 100 { return .disabled }
            if let charge = currentCharge ?? battery?.systemChargePercent,
               lowerLimit < upperLimit, charge >= lowerLimit, charge < upperLimit, chargeControlMode != .native {
                return .sailing
            }
            return .holding
        }
        return .unknown
    }
}
