import BrimCore
import SwiftUI

struct PowerFlowView: View {
    let power: PowerTelemetry?
    let state: TelemetryState?
    let panelState: PanelState
    let strings: BrimL10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var acPower: Double? { power?.calculations.acPower }
    private var batteryPower: Double? { power?.calculations.batteryPower }
    private var acFlow: Bool { (acPower ?? 0) >= 0.5 }
    private var batteryFlow: Bool { abs(batteryPower ?? 0) >= 0.5 }
    private var hasActiveFlow: Bool { acFlow || batteryFlow }
    private var discharging: Bool { (batteryPower ?? 0) < 0 }
    private var supplyWarning: Bool { power?.hasSupplyWarning(state: state) == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(strings.t("Power Flow", "功率流向"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if let adapterDetail {
                    Text(adapterDetail)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            HStack(alignment: .top, spacing: 0) {
                node(
                    strings.t("Adapter", "适配器"),
                    symbol: "powerplug.fill",
                    watts: watts(acPower),
                    color: acFlow ? Color(red: 0.22, green: 0.78, blue: 0.88) : .secondary,
                    warning: supplyWarning
                )
                node(
                    strings.t("System", "系统"),
                    symbol: "laptopcomputer",
                    watts: watts(power?.calculations.systemPower),
                    color: .primary.opacity(0.78)
                )
                node(
                    strings.t("Battery", "电池"),
                    symbol: batterySymbol,
                    watts: batteryWatts,
                    color: batteryFlow
                        ? (discharging ? .orange : Color(red: 0.20, green: 0.82, blue: 0.52))
                        : .secondary
                )
            }
            .background(alignment: .top) {
                TimelineView(
                    .animation(
                        minimumInterval: 1.0 / 30.0,
                        paused: !panelState.isOpen || !hasActiveFlow || reduceMotion
                    )
                ) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1) * 18
                    Canvas { context, size in
                        let spacing = size.width / 3
                        let center = size.width / 2
                        drawLink(
                            context,
                            from: center - spacing + 21,
                            to: center - 21,
                            active: acFlow,
                            color: Color(red: 0.22, green: 0.78, blue: 0.88),
                            phase: phase,
                            y: size.height / 2
                        )
                        drawLink(
                            context,
                            from: center + 21,
                            to: center + spacing - 21,
                            active: batteryFlow,
                            color: discharging ? .orange : Color(red: 0.20, green: 0.82, blue: 0.52),
                            phase: phase,
                            y: size.height / 2,
                            reversed: discharging
                        )
                    }
                    .frame(height: 34)
                }
                .accessibilityHidden(true)
            }
        }
        .brimGlassCard(horizontalPadding: 14, verticalPadding: 11)
    }

    private var batterySymbol: String {
        if batteryFlow && !discharging { return "battery.100percent.bolt" }
        return "battery.75percent"
    }

    private var adapterDetail: String? {
        guard let adapter = power?.adapter else { return nil }
        if let rated = adapter.ratedWatts, rated > 0 { return "\(rated)W PD" }
        if adapter.inputVoltage > 0 || adapter.inputAmperage != 0 {
            return "\(adapter.inputVoltage.formatted(.number.precision(.fractionLength(1))))V · \(adapter.inputAmperage.formatted(.number.precision(.fractionLength(1))))A"
        }
        return nil
    }

    private var batteryWatts: String {
        guard let batteryPower else { return "—" }
        let sign = batteryPower >= 0.05 ? "+" : batteryPower <= -0.05 ? "−" : ""
        return sign + watts(abs(batteryPower))
    }

    private func watts(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(1)))) W" } ?? "—"
    }

    private func node(
        _ title: String,
        symbol: String,
        watts: String,
        color: Color,
        warning: Bool = false
    ) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                Circle()
                    .fill(color.opacity(color == .secondary ? 0.04 : 0.14))
                Circle()
                    .strokeBorder(
                        color == .secondary ? Color.primary.opacity(0.10) : color.opacity(0.32),
                        lineWidth: 0.6
                    )
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(color)
            }
            .frame(width: 34, height: 34)
            .overlay(alignment: .topTrailing) {
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                        .background(.regularMaterial, in: Circle())
                        .offset(x: 4, y: -2)
                        .help(strings.t("Charger connected but delivering 0 W", "已连接充电器但输入功率为 0 W"))
                        .accessibilityLabel(strings.t("Charger connected but delivering 0 W", "已连接充电器但输入功率为 0 W"))
                }
            }

            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(watts)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func drawLink(
        _ context: GraphicsContext, from start: CGFloat, to end: CGFloat, active: Bool,
        color: Color, phase: CGFloat, y: CGFloat, reversed: Bool = false
    ) {
        guard end > start else { return }
        let line = Path { path in
            path.move(to: CGPoint(x: start, y: y))
            path.addLine(to: CGPoint(x: end, y: y))
        }
        context.stroke(line, with: .color(.primary.opacity(0.12)), lineWidth: 1)
        guard active else { return }
        context.stroke(
            line,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: 1.6,
                lineCap: .round,
                dash: [3, 4],
                dashPhase: reversed ? phase : -phase
            )
        )
        let tip = reversed ? start : end
        let tail = tip + (reversed ? 4.5 : -4.5)
        let arrow = Path { path in
            path.move(to: CGPoint(x: tail, y: y - 3))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.addLine(to: CGPoint(x: tail, y: y + 3))
        }
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
    }
}

extension PowerTelemetry {
    func hasSupplyWarning(state: TelemetryState?) -> Bool {
        let discharging = calculations.batteryPower < 0
        return state?.pluggedIn == true && state?.adapterEnabled != false
            && adapter.externalConnected == true
            && calculations.acPower < 0.5
            && (discharging || state?.statusMode == .discharging || state?.statusMode == .autoDischarging)
    }
}
