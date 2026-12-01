import BrimCore
import SwiftUI

struct ChargeHeroCard: View {
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let hasCalibration: Bool
    let preferences: AppPreferences
    let isPopoverOpen: Bool
    @State private var hardwareOverride: Bool?

    private var strings: BrimL10n { preferences.strings }
    private var status: (title: String, symbol: String, color: Color) {
        state.presentation(battery: battery, hasCalibration: hasCalibration, strings: strings)
    }
    private var systemCharge: Int? { state.currentCharge ?? battery?.systemChargePercent }
    private var rawCharge: Double? { battery?.rawChargePercent }
    private var hardwareVisible: Bool { (hardwareOverride ?? preferences.preferHardwareCharge) && rawCharge != nil }

    private var chargeText: String {
        if hardwareVisible, let rawCharge { return "\(rawCharge.formatted(.number.precision(.fractionLength(1))))%" }
        return systemCharge.map { "\($0)%" } ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center) {
                Button {
                    hardwareOverride = !hardwareVisible
                } label: {
                    VStack(alignment: .leading, spacing: -1) {
                        Text(chargeText)
                            .font(.system(size: 42, weight: .semibold))
                            .tracking(-2)
                            .monospacedDigit()
                        HStack(spacing: 4) {
                            Text(hardwareVisible ? strings.t("Hardware", "硬件") : "macOS")
                            if rawCharge != nil {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 8, weight: .semibold))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(rawCharge == nil)
                .help(rawCharge == nil ? strings.t("Hardware charge is unavailable", "硬件电量不可用")
                      : strings.t("Switch between macOS and hardware charge", "在 macOS 和硬件电量之间切换"))
                .accessibilityLabel(hardwareVisible ? strings.t("Hardware charge", "硬件电量")
                                    : strings.t("macOS charge", "macOS 电量"))
                .accessibilityValue(chargeText)

                Spacer(minLength: 8)
                Label(status.title, systemImage: status.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(status.color.opacity(0.10), in: Capsule())
            }
            chargeBar
            HStack(spacing: 7) {
                if let timeRemaining {
                    ViewThatFits(in: .horizontal) {
                        Label(timeRemaining, systemImage: "clock")
                            .fixedSize()
                        Text(timeRemaining).lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let temperature = state.batteryTemperatureC ?? battery?.temperatureC {
                    let reading = preferences.temperatureUnit.format(temperature)
                    let color: Color = state.heatProtectionActive == true || state.statusMode == .heatProtection
                        ? .red : temperature > 33 ? .orange : .secondary
                    Label(reading, systemImage: "thermometer.medium")
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(color.opacity(0.09), in: Capsule())
                        .fixedSize()
                        .accessibilityLabel(strings.dashboard.temperature)
                        .accessibilityValue(reading)
                }
                Text(state.chargeControlMode.daemonLabel(strings: strings))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.primary.opacity(0.055), in: Capsule())
                    .fixedSize()
                    .help(strings.dashboard.chargeControl)
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
        }
        .popoverSurface()
        .onChange(of: isPopoverOpen) { _, isOpen in
            if !isOpen { hardwareOverride = nil }
        }
        .onChange(of: preferences.preferHardwareCharge) { hardwareOverride = nil }
    }

    private var timeRemaining: String? {
        guard let minutes = battery?.timeRemainingMinutes, minutes > 0 else { return nil }
        let hours = minutes / 60
        let remainder = minutes % 60
        let duration = hours == 0 ? "\(remainder)m" : remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m"
        let chineseDuration = hours == 0 ? "\(remainder) 分钟" : remainder == 0 ? "\(hours) 小时"
            : "\(hours) 小时 \(remainder) 分钟"
        if (battery?.charging ?? state.charging) == true {
            return strings.t("\(duration) to full", "距充满还有 \(chineseDuration)")
        }
        return strings.t("\(duration) remaining", "剩余 \(chineseDuration)")
    }

    private var chargeBar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let upper = width * Self.fraction(Double(state.upperLimit))
            let lower = width * Self.fraction(Double(state.lowerLimit))
            let charge = hardwareVisible ? rawCharge ?? 0 : Double(systemCharge ?? 0)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.09))
                Capsule().fill(status.color.opacity(0.8))
                    .frame(width: width * Self.fraction(charge))
                if lower < upper {
                    Rectangle().fill(.blue.opacity(0.30))
                        .frame(width: upper - lower)
                        .offset(x: lower)
                }
                if state.capabilities.chargingControl {
                    Rectangle().fill(.primary.opacity(0.6))
                        .frame(width: 1)
                        .offset(x: max(0, min(upper - 0.5, width - 1)))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 7)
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
        case .charging: (title, "bolt.fill", .green)
        case .holding: (title, "powerplug.fill", .teal)
        case .sailing: (title, "wind", .blue)
        case .topUp: (title, "arrow.up.circle.fill", .mint)
        case .autoDischarging, .discharging: (title, "arrow.down.circle.fill", .orange)
        case .heatProtection: (title, "thermometer.high", .red)
        case .calibrating: (title, "gauge.with.dots.needle.67percent", .indigo)
        case .onBattery: (title, "battery.50percent", .secondary)
        case .disabled: (strings.t("Paused", "已暂停"), "slash.circle", .secondary)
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
