import BrimCore
import SwiftUI

struct ChargeHeroCard: View {
    let state: TelemetryState
    let battery: PowerTelemetry.Battery?
    let hasCalibration: Bool
    @State private var showsHardware = false

    private var status: (title: String, symbol: String, color: Color) {
        state.presentation(battery: battery, hasCalibration: hasCalibration)
    }
    private var systemCharge: Int? { state.currentCharge ?? battery?.systemChargePercent }
    private var rawCharge: Double? { battery?.rawChargePercent }
    private var hardwareVisible: Bool { showsHardware && rawCharge != nil }

    private var chargeText: String {
        if hardwareVisible, let rawCharge { return "\(rawCharge.formatted(.number.precision(.fractionLength(1))))%" }
        return systemCharge.map { "\($0)%" } ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center) {
                Button {
                    showsHardware.toggle()
                } label: {
                    VStack(alignment: .leading, spacing: -1) {
                        Text(chargeText)
                            .font(.system(size: 42, weight: .semibold))
                            .tracking(-2)
                            .monospacedDigit()
                        HStack(spacing: 4) {
                            Text(hardwareVisible ? "Hardware" : "macOS")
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
                .help(rawCharge == nil ? "Hardware charge is unavailable" : "Switch between macOS and hardware charge")
                .accessibilityLabel(hardwareVisible ? "Hardware charge" : "macOS charge")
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
                    let color: Color = state.heatProtectionActive == true || state.statusMode == .heatProtection
                        ? .red : temperature > 33 ? .orange : .secondary
                    Label("\(temperature.formatted(.number.precision(.fractionLength(1)))) °C",
                          systemImage: "thermometer.medium")
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(color.opacity(0.09), in: Capsule())
                        .fixedSize()
                        .accessibilityLabel("Battery temperature")
                        .accessibilityValue("\(temperature.formatted(.number.precision(.fractionLength(1)))) degrees Celsius")
                }
                Text(state.chargeControlMode.title)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.primary.opacity(0.055), in: Capsule())
                    .fixedSize()
                    .help("Charge control mode")
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
        }
        .popoverSurface()
    }

    private var timeRemaining: String? {
        guard let minutes = battery?.timeRemainingMinutes, minutes > 0 else { return nil }
        let hours = minutes / 60
        let remainder = minutes % 60
        let duration = hours == 0 ? "\(remainder)m" : remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m"
        return "\(duration) \((battery?.charging ?? state.charging) == true ? "to full" : "remaining")"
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

    func presentation(battery: PowerTelemetry.Battery?, hasCalibration: Bool) -> (title: String, symbol: String, color: Color) {
        let mode = statusMode == .unknown ? nil : statusMode
        return switch mode ?? inferredStatus(battery: battery, hasCalibration: hasCalibration) {
        case .charging: ("Charging", "bolt.fill", .green)
        case .holding: ("Holding", "powerplug.fill", .teal)
        case .sailing: ("Sailing", "wind", .blue)
        case .topUp: ("Top Up", "arrow.up.circle.fill", .mint)
        case .autoDischarging: ("Auto Discharging", "arrow.down.circle.fill", .orange)
        case .discharging: ("Discharging", "arrow.down.circle.fill", .orange)
        case .heatProtection: ("Heat Protection", "thermometer.high", .red)
        case .calibrating: ("Calibrating", "gauge.with.dots.needle.67percent", .indigo)
        case .onBattery: ("On Battery", "battery.50percent", .secondary)
        case .disabled: ("Paused", "slash.circle", .secondary)
        case .unknown:
            if pluggedIn == true { ("Plugged In", "powerplug", .secondary) }
            else { ("Power Source Unavailable", "battery.0percent", .secondary) }
        }
    }

    private func inferredStatus(battery: PowerTelemetry.Battery?, hasCalibration: Bool) -> BrimStatusMode {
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

extension ChargeControlMode {
    var title: String {
        switch self {
        case .legacy: "Legacy"
        case .firmware: "Firmware"
        case .native: "Native"
        case .adapter: "Adapter"
        case .unsupported: "Unsupported"
        case .unknown: "Unknown"
        }
    }
}
