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
        VStack(alignment: .leading, spacing: 9) {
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
                    active: acFlow,
                    semanticTint: nil,
                    warning: supplyWarning
                )
                node(
                    strings.t("System", "系统"),
                    symbol: "laptopcomputer",
                    watts: watts(power?.calculations.systemPower),
                    active: true,
                    semanticTint: nil
                )
                node(
                    strings.t("Battery", "电池"),
                    symbol: batterySymbol,
                    watts: batteryWatts,
                    active: batteryFlow,
                    semanticTint: batteryFlow ? (discharging ? .orange : .green) : nil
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
                    let neutralFlowColor: Color = colorScheme == .dark
                        ? Color.white.opacity(0.68)
                        : Color.black.opacity(0.55)
                    Canvas { context, size in
                        let spacing = size.width / 3
                        let center = size.width / 2
                        drawLink(
                            context,
                            from: center - spacing + 20,
                            to: center - 20,
                            active: acFlow,
                            color: neutralFlowColor,
                            phase: phase,
                            y: size.height / 2
                        )
                        drawLink(
                            context,
                            from: center + 20,
                            to: center + spacing - 20,
                            active: batteryFlow,
                            color: discharging ? .orange : .green,
                            phase: phase,
                            y: size.height / 2,
                            reversed: discharging
                        )
                    }
                    .frame(height: 32)
                }
                .accessibilityHidden(true)
            }
        }
        .brimGlassCard(horizontalPadding: 13, verticalPadding: 10)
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
        active: Bool,
        semanticTint: Color?,
        warning: Bool = false
    ) -> some View {
        let iconColor: Color = if let semanticTint {
            semanticTint
        } else {
            active ? .primary.opacity(0.92) : .secondary.opacity(0.65)
        }
        let circleFill: Color = if let semanticTint {
            semanticTint.opacity(colorScheme == .dark ? 0.16 : 0.12)
        } else if colorScheme == .dark {
            Color.white.opacity(active ? 0.11 : 0.05)
        } else {
            Color.black.opacity(active ? 0.06 : 0.03)
        }
        let strokeColor: Color = if let semanticTint {
            semanticTint.opacity(0.32)
        } else if colorScheme == .dark {
            Color.white.opacity(active ? 0.20 : 0.10)
        } else {
            Color.black.opacity(active ? 0.12 : 0.06)
        }

        return VStack(spacing: 4) {
            ZStack {
                Circle().fill(circleFill)
                Circle().strokeBorder(strokeColor, lineWidth: 0.5)
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(iconColor)
            }
            .frame(width: 32, height: 32)
            .overlay(alignment: .topTrailing) {
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(2)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .offset(x: 4, y: -2)
                        .help(strings.t("Charger connected but delivering 0 W", "已连接充电器但输入功率为 0 W"))
                        .accessibilityLabel(strings.t("Charger connected but delivering 0 W", "已连接充电器但输入功率为 0 W"))
                }
            }

            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(watts)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(active ? .primary : .secondary)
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
        context.stroke(line, with: .color(.primary.opacity(0.11)), lineWidth: 1)
        guard active else { return }
        context.stroke(
            line,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: 1.4,
                lineCap: .round,
                dash: [2.5, 4],
                dashPhase: reversed ? phase : -phase
            )
        )
        let tip = reversed ? start : end
        let tail = tip + (reversed ? 4 : -4)
        let arrow = Path { path in
            path.move(to: CGPoint(x: tail, y: y - 2.8))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.addLine(to: CGPoint(x: tail, y: y + 2.8))
        }
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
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
