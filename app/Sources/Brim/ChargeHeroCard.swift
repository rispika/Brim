import BrimCore
import SwiftUI

struct ChargeHeroCard: View {
    let state: TelemetryState
    let power: PowerTelemetry?
    let hasCalibration: Bool
    let preferences: AppPreferences
    let isPopoverOpen: Bool
    @State private var hardwareOverride: Bool?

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button {
                    hardwareOverride = !hardwareVisible
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(chargeText)
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                            .tracking(-1.5)
                            .monospacedDigit()
                        if rawCharge != nil {
                            Text(hardwareVisible ? strings.t("RAW", "硬件") : "macOS")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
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

                // Single refined semantic status pill — no secondary badge spam.
                HStack(spacing: 5) {
                    Image(systemName: status.symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(status.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(status.color)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(status.color.opacity(0.14), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(status.color.opacity(0.26), lineWidth: 0.6)
                        .allowsHitTesting(false)
                }
            }

            chargeBar

            // Plain-language AlDente-style status explanation.
            Text(state.plainStatusExplanation(power: power, hasCalibration: hasCalibration, strings: strings))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            // Clean typographic metadata strip — no nested pills.
            if !metadataItems.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(metadataItems.enumerated()), id: \.offset) { index, item in
                        if index > 0 {
                            Text("  ·  ")
                                .foregroundStyle(.quaternary)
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
        .brimGlassCard(elevated: true, tint: status.color)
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
            color: .secondary.opacity(0.85)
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

    private var chargeBar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let upper = width * Self.fraction(Double(state.upperLimit))
            let lower = width * Self.fraction(Double(state.lowerLimit))
            let charge = hardwareVisible ? rawCharge ?? 0 : Double(systemCharge ?? 0)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.10))
                if lower < upper && state.chargeControlMode != .native {
                    Rectangle().fill(Color.blue.opacity(0.24))
                        .frame(width: upper - lower)
                        .offset(x: lower)
                }
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [status.color.opacity(0.85), status.color],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, width * Self.fraction(charge)))
                if state.capabilities.chargingControl && state.upperLimit < 100 {
                    Capsule()
                        .fill(Color.primary.opacity(0.75))
                        .frame(width: 2, height: 8)
                        .offset(x: max(0, min(upper - 1, width - 2)))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private static func fraction(_ value: Double) -> Double { min(max(value, 0), 100) / 100 }
}

extension TelemetryState {
    var chargeControlPaused: Bool { statusMode == .disabled || config?.disableUntil != nil }

    func presentation(battery: PowerTelemetry.Battery?, hasCalibration: Bool, strings: BrimL10n)
        -> (title: String, symbol: String, color: Color)
    {
        let mode = displayStatusMode(battery: battery, hasCalibration: hasCalibration)
        let title = strings.status.mode(mode)
        return switch mode {
        case .charging: (title, "bolt.fill", Color(red: 0.20, green: 0.82, blue: 0.52))
        case .holding: (title, "powerplug.fill", Color(red: 0.22, green: 0.78, blue: 0.80))
        case .sailing: (title, "wind", Color(red: 0.30, green: 0.64, blue: 0.98))
        case .topUp: (title, "arrow.up.circle.fill", Color(red: 0.22, green: 0.85, blue: 0.68))
        case .autoDischarging, .discharging: (title, "arrow.down.circle.fill", .orange)
        case .heatProtection: (title, "thermometer.high", .red)
        case .calibrating: (title, "gauge.with.dots.needle.67percent", .indigo)
        case .onBattery: (title, "battery.50percent", .secondary)
        case .disabled: (strings.t("Paused", "已暂停"), "pause.circle", .secondary)
        case .unknown:
            if pluggedIn == true { (strings.status.pluggedIn, "powerplug", .secondary) }
            else { (strings.status.powerSourceUnavailable, "battery.0percent", .secondary) }
        }
    }

    func displayStatusMode(battery: PowerTelemetry.Battery?, hasCalibration: Bool) -> BrimStatusMode {
        if let statusMode, statusMode != .unknown { return statusMode }
        if hasCalibration { return .calibrating }
        if heatProtectionActive == true { return .heatProtection }
        if chargeControlPaused { return .disabled }
        if config?.chargeOnceTarget == 100 { return .topUp }
        if autoDischargeActive == true { return .autoDischarging }
        if pluggedIn == false { return .onBattery }
        if pluggedIn == true, adapterEnabled == false { return .discharging }
        if (battery?.charging ?? charging) == true { return .charging }
        if pluggedIn == true, capabilities.chargingControl {
            if let charge = currentCharge ?? battery?.systemChargePercent,
               lowerLimit < upperLimit, charge >= lowerLimit, charge < upperLimit, chargeControlMode != .native {
                return .sailing
            }
            return .holding
        }
        return .unknown
    }
}
