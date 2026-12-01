import BrimCore
import SwiftUI

struct PowerFlowView: View {
    let power: PowerTelemetry?
    let state: TelemetryState?
    let panelState: PanelState
    let strings: BrimL10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var acPower: Double? { power?.calculations.acPower }
    private var batteryPower: Double? { power?.calculations.batteryPower }
    private var acFlow: Bool { (acPower ?? 0) >= 0.5 }
    private var batteryFlow: Bool { abs(batteryPower ?? 0) >= 0.5 }
    private var hasActiveFlow: Bool { acFlow || batteryFlow }
    private var discharging: Bool { (batteryPower ?? 0) < 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(strings.dashboard.powerFlow)
                .font(.system(size: 12, weight: .semibold))
            HStack(alignment: .top, spacing: 0) {
                node(strings.t("Adapter", "适配器"), symbol: "powerplug", watts: watts(acPower), subtitle: adapterDetail,
                     color: acFlow ? .cyan : .secondary, warning: power?.hasSupplyWarning(state: state) == true)
                node(strings.dashboard.systemPower, symbol: "laptopcomputer", watts: watts(power?.calculations.systemPower),
                     subtitle: nil, color: .secondary)
                node(strings.dashboard.batteryPower, symbol: "battery.75percent", watts: batteryWatts, subtitle: nil,
                     color: batteryFlow ? (discharging ? .orange : .green) : .secondary)
            }
            .background(alignment: .top) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                        paused: !panelState.isOpen || !hasActiveFlow || reduceMotion)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1) * 18
                    Canvas { context, size in
                        let spacing = size.width / 3
                        let center = size.width / 2
                        drawLink(context, from: center - spacing + 18, to: center - 18,
                                 active: acFlow, color: batteryFlow && !discharging ? .blue : .cyan,
                                 phase: phase, y: size.height / 2)
                        drawLink(context, from: center + 18, to: center + spacing - 18,
                                 active: batteryFlow, color: discharging ? .orange : .green,
                                 phase: phase, y: size.height / 2, reversed: discharging)
                    }
                    .frame(height: 30)
                }
                .accessibilityHidden(true)
            }
        }
        .popoverSurface(verticalPadding: 9)
    }

    private var adapterDetail: String? {
        guard let adapter = power?.adapter else { return nil }
        if let rated = adapter.ratedWatts, rated > 0 { return "\(rated) W PD" }
        if adapter.inputVoltage > 0 || adapter.inputAmperage != 0 {
            return "\(adapter.inputVoltage.formatted(.number.precision(.fractionLength(1)))) V · \(adapter.inputAmperage.formatted(.number.precision(.fractionLength(1)))) A"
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
        _ title: String, symbol: String, watts: String, subtitle: String?, color: Color, warning: Bool = false
    ) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.09), in: Circle())
                .overlay(alignment: .topTrailing) {
                    if warning {
                        let message = strings.t("Charger connected but delivering 0 W", "充电器已连接，输出功率为 0 W")
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange)
                            .background(.regularMaterial, in: Circle())
                            .offset(x: 4, y: -1)
                            .help(message)
                            .accessibilityLabel(message)
                    }
                }
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(watts)
                .font(.system(size: 15, weight: .semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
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
        context.stroke(line, with: .color(.primary.opacity(0.13)), lineWidth: 1)
        guard active else { return }
        context.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3],
                                          dashPhase: reversed ? phase : -phase))
        let tip = reversed ? start : end
        let tail = tip + (reversed ? 4 : -4)
        let arrow = Path { path in
            path.move(to: CGPoint(x: tail, y: y - 3))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.addLine(to: CGPoint(x: tail, y: y + 3))
        }
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
    }
}

extension PowerTelemetry {
    func hasSupplyWarning(state: TelemetryState?) -> Bool {
        state?.pluggedIn == true && state?.adapterEnabled != false
            && adapter.externalConnected == true && calculations.acPower < 0.5
            && (calculations.batteryPower < 0 || state?.statusMode == .discharging || state?.statusMode == .autoDischarging)
    }
}
