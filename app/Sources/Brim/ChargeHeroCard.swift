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

    private var statusTextColor: Color {
        let mode = state.displayStatusMode(battery: battery, hasCalibration: hasCalibration)
        switch mode {
        case .heatProtection: return .red
        case .discharging, .autoDischarging: return .orange
        default: return .primary.opacity(0.88)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Button {
                    hardwareOverride = !hardwareVisible
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(chargeText)
                            .font(.system(size: 38, weight: .semibold, design: .rounded))
                            .tracking(-1.4)
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        if rawCharge != nil {
                            Text(hardwareVisible ? strings.t("RAW", "硬件") : "macOS")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                                    in: Capsule()
                                )
                        }
                    }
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

                Spacer(minLength: 6)

                // Quiet Apple-style status indicator: single semantic dot + clean monochrome label.
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 7, height: 7)
                    Text(status.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(statusTextColor)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }

            // Plain-language status explanation + compact telemetry metadata.
            VStack(alignment: .leading, spacing: 4) {
                Text(state.plainStatusExplanation(power: power, hasCalibration: hasCalibration, strings: strings))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if !metadataItems.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(Array(metadataItems.enumerated()), id: \.offset) { index, item in
                            if index > 0 {
                                Text("  ·  ")
                                    .foregroundStyle(.secondary.opacity(0.45))
                            }
                            HStack(spacing: 3) {
                                if let symbol = item.symbol {
                                    Image(systemName: symbol)
                                        .font(.system(size: 9.5, weight: .medium))
                                }
                                Text(item.text)
                            }
                            .foregroundStyle(item.color)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                }
            }

            BrimHairline()
                .padding(.vertical, 1)

            // Unified Apple Control Center charge limit slider inside the primary glass module.
            ChargeLimitSliderView(
                actions: actions,
                state: state,
                battery: battery,
                strings: strings,
                embedded: true
            )
        }
        .brimGlassCard(horizontalPadding: 14, verticalPadding: 12, elevated: true)
        .onChange(of: isPopoverOpen) { _, isOpen in
            if !isOpen { hardwareOverride = nil }
        }
        .onChange(of: preferences.preferHardwareCharge) { hardwareOverride = nil }
    }

    private struct MetadataItem {
        let text: String
        let symbol: String?
        let color: Color
    }

    private var metadataItems: [MetadataItem] {
        var items: [MetadataItem] = []
        if let temperature = state.batteryTemperatureC ?? battery?.temperatureC, temperature > 0 {
            let color: Color = state.heatProtectionActive == true || state.statusMode == .heatProtection
                ? .red : temperature > 33 ? .orange : .secondary
            items.append(MetadataItem(
                text: preferences.temperatureUnit.format(temperature),
                symbol: "thermometer.medium",
                color: color
            ))
        }
        if let timeRemaining {
            items.append(MetadataItem(text: timeRemaining, symbol: "clock", color: .secondary))
        }
        items.append(MetadataItem(
            text: state.chargeControlMode.daemonLabel(strings: strings),
            symbol: nil,
            color: .secondary
        ))
        return items
    }

    private var timeRemaining: String? {
        guard let minutes = battery?.timeRemainingMinutes, minutes > 0 else { return nil }
        let hours = minutes / 60
        let remainder = minutes % 60
        let duration = hours == 0 ? "\(remainder)m" : remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m"
        let chineseDuration = hours == 0 ? "\(remainder) 分钟" : remainder == 0 ? "\(hours) 小时"
            : "\(hours) 小时 \(remainder) 分钟"
        if (battery?.charging ?? state.charging) == true {
            return strings.t("\(duration) to full", "约 \(chineseDuration) 充满")
        }
        return strings.t("\(duration) left", "剩余 \(chineseDuration)")
    }
}

extension TelemetryState {
    /// Only true during an explicit timed pause (not when the user raises the limit to 100%).
    var chargeControlPaused: Bool { config?.disableUntil != nil }

    func presentation(battery: PowerTelemetry.Battery?, hasCalibration: Bool, strings: BrimL10n)
        -> (title: String, symbol: String, color: Color)
    {
        let mode = displayStatusMode(battery: battery, hasCalibration: hasCalibration)
        let title = strings.status.mode(mode)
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
