import BrimCore
import SwiftUI

/// AlDente-style 3-route MacBook electrical power topology:
///   - Adapter (top center) branches directly to BOTH System (bottom-left) and Battery (bottom-right)
///   - Battery connects directly to System along the bottom bus when discharging or supplementing AC.
struct PowerFlowView: View {
    let power: PowerTelemetry?
    let state: TelemetryState?
    let panelState: PanelState
    let strings: BrimL10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var acPower: Double? { power?.calculations.acPower }
    private var batteryPower: Double? { power?.calculations.batteryPower }
    private var systemPower: Double? { power?.calculations.systemPower }

    private var acActive: Bool { (acPower ?? 0) >= 0.5 }
    private var chargingBattery: Bool { (batteryPower ?? 0) >= 0.5 }
    private var dischargingBattery: Bool { (batteryPower ?? 0) <= -0.5 }
    private var acToSystemActive: Bool { acActive && (systemPower ?? 0) >= 0.5 }
    private var acToBatteryActive: Bool { acActive && chargingBattery }
    private var batteryToSystemActive: Bool { dischargingBattery }
    private var hasAnyFlow: Bool { acToSystemActive || acToBatteryActive || batteryToSystemActive }
    private var supplyWarning: Bool { power?.hasSupplyWarning(state: state) == true }

    var body: some View {
        topologyDiagram
            .frame(height: 126)
            .brimGlassCard(horizontalPadding: 12, verticalPadding: 8)
    }

    private var flowStatus: String? {
        if acToSystemActive && acToBatteryActive {
            return strings.t("Charging & Powering", "同步供电并充电")
        } else if acToSystemActive && batteryToSystemActive {
            return strings.t("Dual Supply", "适配器 + 电池双路供电")
        } else if acToSystemActive {
            return strings.t("Direct AC", "适配器直供电")
        } else if batteryToSystemActive {
            return strings.t("On Battery", "电池供电")
        } else if acActive {
            return strings.t("Idle", "待机")
        }
        return nil
    }

    private var topologyDiagram: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let cx = w / 2
            let leftX = max(52, w * 0.22)
            let rightX = min(w - 52, w * 0.78)
            let adapterCenterY: CGFloat = 15
            let stemTopY: CGFloat = 30
            let busY: CGFloat = 46
            let bottomCircleY: CGFloat = 78
            let circleRadius: CGFloat = 15
            let nodeTop = bottomCircleY - circleRadius
            let nodeHeight = geometry.size.height - nodeTop
            let nodeCenterY = nodeTop + nodeHeight / 2
            let arrowGap: CGFloat = 4
            let downArrowTipY = nodeTop - arrowGap
            let leftArrowTipX = leftX + circleRadius + arrowGap
            let headingWidth = w * 0.30

            ZStack {
                // Animated 3-route electrical bus canvas
                TimelineView(
                    .animation(
                        minimumInterval: 1.0 / 30.0,
                        paused: !panelState.isOpen || !hasAnyFlow || reduceMotion
                    )
                ) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let phase = t.truncatingRemainder(dividingBy: 1) * 18
                    let pulse = 0.5 + 0.5 * sin(t * .pi * 1.4)
                    let neutralFlow: Color = colorScheme == .dark
                        ? Color.white.opacity(0.75)
                        : Color.black.opacity(0.62)

                    Canvas { context, _ in
                        let dormant = Color.primary.opacity(0.12)
                        let corner: CGFloat = 10

                        // Route 1: Adapter -> System (top-center down to bus, left, then down into System)
                        let acToSys = Path { p in
                            p.move(to: CGPoint(x: cx, y: stemTopY))
                            p.addLine(to: CGPoint(x: cx, y: busY - corner))
                            p.addQuadCurve(
                                to: CGPoint(x: cx - corner, y: busY),
                                control: CGPoint(x: cx, y: busY)
                            )
                            p.addLine(to: CGPoint(x: leftX + corner, y: busY))
                            p.addQuadCurve(
                                to: CGPoint(x: leftX, y: busY + corner),
                                control: CGPoint(x: leftX, y: busY)
                            )
                            p.addLine(to: CGPoint(x: leftX, y: downArrowTipY - 1))
                        }

                        // Route 2: Adapter -> Battery (top-center down to bus, right, then down into Battery)
                        let acToBatt = Path { p in
                            p.move(to: CGPoint(x: cx, y: stemTopY))
                            p.addLine(to: CGPoint(x: cx, y: busY - corner))
                            p.addQuadCurve(
                                to: CGPoint(x: cx + corner, y: busY),
                                control: CGPoint(x: cx, y: busY)
                            )
                            p.addLine(to: CGPoint(x: rightX - corner, y: busY))
                            p.addQuadCurve(
                                to: CGPoint(x: rightX, y: busY + corner),
                                control: CGPoint(x: rightX, y: busY)
                            )
                            p.addLine(to: CGPoint(x: rightX, y: downArrowTipY - 1))
                        }

                        // Route 3: Battery -> System (horizontal bottom bus right-to-left)
                        let battToSys = Path { p in
                            p.move(to: CGPoint(x: rightX - circleRadius - arrowGap, y: bottomCircleY))
                            p.addLine(to: CGPoint(x: leftArrowTipX + 1, y: bottomCircleY))
                        }

                        // Draw dormant rails so all 3 electrical paths are always clearly legible.
                        let railStyle = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                        context.stroke(acToSys, with: .color(dormant), style: railStyle)
                        context.stroke(acToBatt, with: .color(dormant), style: railStyle)
                        context.stroke(battToSys, with: .color(dormant), style: railStyle)

                        // Luminous optical halo under active energy paths
                        if hasAnyFlow && !reduceMotion {
                            let haloStyle = StrokeStyle(
                                lineWidth: 4.5 + 1.5 * pulse,
                                lineCap: .round,
                                lineJoin: .round
                            )
                            if acToSystemActive {
                                context.stroke(acToSys, with: .color(neutralFlow.opacity(0.09 + 0.06 * pulse)), style: haloStyle)
                            }
                            if acToBatteryActive {
                                context.stroke(acToBatt, with: .color(Color.green.opacity(0.15 + 0.09 * pulse)), style: haloStyle)
                            }
                            if batteryToSystemActive {
                                context.stroke(battToSys, with: .color(Color.orange.opacity(0.15 + 0.09 * pulse)), style: haloStyle)
                            }
                        }

                        // Active animated flows
                        let flowStyle = StrokeStyle(
                            lineWidth: 1.8,
                            lineCap: .round,
                            lineJoin: .round,
                            dash: [3, 4.5],
                            dashPhase: -phase
                        )
                        if acToSystemActive {
                            context.stroke(acToSys, with: .color(neutralFlow), style: flowStyle)
                            drawDownArrow(context, x: leftX, tipY: downArrowTipY, color: neutralFlow)
                        }
                        if acToBatteryActive {
                            context.stroke(acToBatt, with: .color(.green), style: flowStyle)
                            drawDownArrow(context, x: rightX, tipY: downArrowTipY, color: .green)
                        }
                        if batteryToSystemActive {
                            context.stroke(battToSys, with: .color(.orange), style: flowStyle)
                            drawLeftArrow(context, tipX: leftArrowTipX, y: bottomCircleY, color: .orange)
                        }

                        // Central power bus junction dot with delicate luminous specular pulse
                        let junctionRect = CGRect(x: cx - 3, y: busY - 3, width: 6, height: 6)
                        let junctionColor: Color = acToBatteryActive ? .green : (acToSystemActive ? neutralFlow : dormant)
                        if hasAnyFlow && !reduceMotion && (acToSystemActive || acToBatteryActive) {
                            let haloRadius = 5.5 + 2.5 * pulse
                            let haloRect = CGRect(
                                x: cx - haloRadius,
                                y: busY - haloRadius,
                                width: haloRadius * 2,
                                height: haloRadius * 2
                            )
                            context.fill(
                                Path(ellipseIn: haloRect),
                                with: .color(junctionColor.opacity(0.24 - 0.10 * pulse))
                            )
                        }
                        context.fill(Path(ellipseIn: junctionRect), with: .color(junctionColor))
                        if hasAnyFlow && !reduceMotion && (acToSystemActive || acToBatteryActive) {
                            let specularRect = CGRect(x: cx - 1.1, y: busY - 1.1, width: 2.2, height: 2.2)
                            context.fill(
                                Path(ellipseIn: specularRect),
                                with: .color(Color.white.opacity(0.55 + 0.25 * pulse))
                            )
                        }
                    }
                }
                .accessibilityHidden(true)

                // Top-Center Node: Power Adapter pill
                adapterNode
                    .position(x: cx, y: adapterCenterY)

                // Bottom-Left Node: Mac / System
                bottomNode(
                    title: strings.t("System", "机器"),
                    symbol: "laptopcomputer",
                    watts: watts(systemPower),
                    active: true,
                    tint: nil,
                    diameter: circleRadius * 2
                )
                .frame(height: nodeHeight, alignment: .top)
                .position(x: leftX, y: nodeCenterY)

                // Bottom-Right Node: Battery
                bottomNode(
                    title: strings.t("Battery", "电池"),
                    symbol: batterySymbol,
                    watts: batteryWatts,
                    active: chargingBattery || dischargingBattery,
                    tint: chargingBattery ? .green : (dischargingBattery ? .orange : nil),
                    diameter: circleRadius * 2
                )
                .frame(height: nodeHeight, alignment: .top)
                .position(x: rightX, y: nodeCenterY)
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.t("Power Flow", "功率流向"))
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if let adapterDetail {
                        Text(adapterDetail)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .frame(width: headingWidth, alignment: .leading)
                .padding(.top, 2)
            }
            .overlay(alignment: .topTrailing) {
                if let flowStatus {
                    Text(flowStatus)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .frame(width: headingWidth, alignment: .trailing)
                        .padding(.top, 2)
                }
            }
        }
    }

    private var adapterNode: some View {
        let adapterText = watts(acPower)

        return HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(colorScheme == .dark ? Color.white.opacity(acActive ? 0.14 : 0.06) : Color.black.opacity(acActive ? 0.07 : 0.03))
                Image(systemName: "powerplug.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(acActive ? Color.primary : Color.secondary.opacity(0.65))
            }
            .frame(width: 24, height: 24)
            .overlay(alignment: .topTrailing) {
                if supplyWarning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(1.5)
                        .background(Color.black.opacity(0.65), in: Circle())
                        .offset(x: 3, y: -3)
                        .help(strings.t("Charger connected but delivering 0 W", "已连接充电器但输入功率为 0 W"))
                }
            }

            Text(adapterText)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(acActive ? .primary : .secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: adapterText)
        }
        .padding(.leading, 4)
        .padding(.trailing, 10)
        .frame(height: 30)
        .modifier(AdapterCapsuleGlassModifier(acActive: acActive, colorScheme: colorScheme))
        .help(strings.t("Power Adapter: \(adapterText)", "电源适配器：\(adapterText)"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t("Power Adapter", "电源适配器"))
        .accessibilityValue(adapterText)
    }

    private func bottomNode(
        title: String,
        symbol: String,
        watts: String,
        active: Bool,
        tint: Color?,
        diameter: CGFloat
    ) -> some View {
        let iconColor: Color = if let tint {
            tint
        } else {
            active ? .primary.opacity(0.92) : .secondary.opacity(0.65)
        }
        let circleFill: Color = if let tint {
            tint.opacity(colorScheme == .dark ? 0.18 : 0.12)
        } else if colorScheme == .dark {
            Color.white.opacity(active ? 0.11 : 0.05)
        } else {
            Color.black.opacity(active ? 0.06 : 0.03)
        }
        let strokeColor: Color = if let tint {
            tint.opacity(0.36)
        } else if colorScheme == .dark {
            Color.white.opacity(active ? 0.22 : 0.10)
        } else {
            Color.black.opacity(active ? 0.12 : 0.06)
        }

        return VStack(spacing: 2) {
            Group {
                if #available(macOS 26.0, *) {
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(iconColor)
                        .frame(width: diameter, height: diameter)
                        .glassEffect(
                            BrimGlass.smokedClearGlass(
                                for: colorScheme,
                                tint: tint.map { $0.opacity(0.32) }
                            ),
                            in: .circle
                        )
                } else {
                    ZStack {
                        Circle().fill(circleFill)
                        Circle().strokeBorder(strokeColor, lineWidth: 0.5)
                        Image(systemName: symbol)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(iconColor)
                    }
                    .frame(width: diameter, height: diameter)
                }
            }

            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(watts)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint ?? (active ? .primary : .secondary))
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: watts)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private var batterySymbol: String {
        if chargingBattery { return "battery.100percent.bolt" }
        if dischargingBattery { return "battery.50percent" }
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

    private func drawDownArrow(_ context: GraphicsContext, x: CGFloat, tipY: CGFloat, color: Color) {
        let arrow = Path { p in
            p.move(to: CGPoint(x: x - 3.2, y: tipY - 4.2))
            p.addLine(to: CGPoint(x: x, y: tipY))
            p.addLine(to: CGPoint(x: x + 3.2, y: tipY - 4.2))
        }
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
    }

    private func drawLeftArrow(_ context: GraphicsContext, tipX: CGFloat, y: CGFloat, color: Color) {
        let arrow = Path { p in
            p.move(to: CGPoint(x: tipX + 4.2, y: y - 3.2))
            p.addLine(to: CGPoint(x: tipX, y: y))
            p.addLine(to: CGPoint(x: tipX + 4.2, y: y + 3.2))
        }
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
    }
}

private struct AdapterCapsuleGlassModifier: ViewModifier {
    let acActive: Bool
    let colorScheme: ColorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(BrimGlass.smokedClearGlass(for: colorScheme), in: .capsule)
        } else {
            content
                .background {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(acActive ? 0.09 : 0.04) : Color.black.opacity(acActive ? 0.05 : 0.025))
                        .overlay {
                            Capsule().strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(acActive ? 0.22 : 0.10) : Color.black.opacity(acActive ? 0.12 : 0.06),
                                lineWidth: 0.5
                            )
                        }
                }
        }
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
