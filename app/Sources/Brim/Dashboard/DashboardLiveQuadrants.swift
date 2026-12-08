import BrimCore
import SwiftUI

/// Two live-only quadrants that were previously buried at the bottom of the dashboard: the cell
/// voltage balance lab and the USB-C PD handshake. Moving them into the 2×2 live grid means no
/// tab has an empty grey placeholder any more, and the data people open the dashboard for is the
/// first thing they see.
struct CellBalanceQuadrant: View {
    let battery: PowerTelemetry.Battery?
    let strings: BrimL10n
    @Environment(\.colorScheme) private var colorScheme

    private var cells: [Int] { battery?.cellVoltagesMV ?? [] }
    private var imbalance: Int { battery?.cellImbalanceMV ?? 0 }
    private var resistance: Int? { battery?.internalResistanceMOhm }

    /// Packs this age drift within ~10 mV; past 30 mV a cell is worth watching.
    private var grade: (title: String, color: Color) {
        guard cells.count >= 2 else { return (strings.t("Unavailable", "不可用"), .secondary) }
        switch imbalance {
        case ..<10: return (strings.t("Excellent", "极佳"), BrimPalette.charging(for: colorScheme))
        case ..<25: return (strings.t("Good", "良好"), BrimPalette.charging(for: colorScheme))
        case ..<50: return (strings.t("Watch", "留意"), BrimPalette.discharge(for: colorScheme))
        default: return (strings.t("Imbalanced", "失衡"), BrimPalette.fault(for: colorScheme))
        }
    }

    /// Healthy cells sit within a few millivolts of each other, so a 3.6–4.3 V axis would draw
    /// three identical bars. The axis is the pack mean ±40 mV instead: bar heights show the
    /// drift between cells, and the exact volts stay printed under each bar.
    private var domain: ClosedRange<Double> {
        let values = cells.map { Double($0) / 1000 }
        guard let mean = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) else {
            return 3.9...4.1
        }
        let low = min(mean - 0.04, values.min() ?? mean)
        let high = max(mean + 0.04, values.max() ?? mean)
        return low...high
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(strings.t("Cell Balance Lab", "电芯电压均衡"))
                    .font(BrimText.cardTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                if cells.count >= 2 {
                    Label("Δ \(imbalance) mV · \(grade.title)", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(grade.color)
                        .lineLimit(1)
                }
            }

            if cells.isEmpty {
                placeholder(strings.t("No per-cell readings from this Mac.", "此 Mac 未提供电芯读数。"))
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { index, millivolts in
                        cellBar(index: index, millivolts: millivolts)
                    }
                }
                .frame(height: 92)

                HStack(spacing: 8) {
                    if let resistance, resistance > 0 {
                        reading(strings.t("Resistance", "内阻"), "\(resistance) mΩ",
                                warn: resistance >= 120)
                    }
                    let faults = battery?.permanentFailureStatus ?? 0
                    let disconnects = battery?.cellDisconnectCount ?? 0
                    reading(strings.t("Self-check", "硬件自检"),
                            faults == 0 && disconnects == 0
                                ? strings.t("0 faults", "0 故障")
                                : strings.t("\(faults) faults", "\(faults) 故障"),
                            warn: faults > 0 || disconnects > 0)
                    Spacer(minLength: 0)
                }
            }
        }
        .brimGlassCard(cornerRadius: BrimGlass.dashboardCardCornerRadius,
                       horizontalPadding: 16, verticalPadding: 14)
    }

    private func cellBar(index: Int, millivolts: Int) -> some View {
        let value = Double(millivolts) / 1000
        let span = domain.upperBound - domain.lowerBound
        let fraction = (value - domain.lowerBound) / span
        let meanFraction = (meanVolts - domain.lowerBound) / span
        return VStack(spacing: 5) {
            GeometryReader { geometry in
                let height = geometry.size.height
                let markerHeight: CGFloat = 9
                // A relative scale, shown as a level marker rather than a fill: three near-equal
                // cells must not look like three identical full bars.
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(BrimGlass.insetFill(for: colorScheme))
                    DashedMeanLine()
                        .offset(y: -max(0, min(height - 1, height * meanFraction)))
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(grade.color)
                        .frame(height: markerHeight)
                        .offset(y: -max(0, min(height - markerHeight, height * fraction - markerHeight / 2)))
                }
            }
            .frame(height: 62)

            Text(value.formatted(.number.precision(.fractionLength(3))))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
            Text(strings.t("Cell \(index + 1)", "电芯 \(index + 1)"))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t("Cell \(index + 1)", "电芯 \(index + 1)"))
        .accessibilityValue("\(value.formatted(.number.precision(.fractionLength(3)))) V")
    }

    private var meanVolts: Double {
        let values = cells.map { Double($0) / 1000 }
        guard !values.isEmpty else { return 4.0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private func reading(_ label: String, _ value: String, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(warn ? BrimPalette.discharge(for: colorScheme) : .primary)
        }
        .lineLimit(1)
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The negotiated USB-C Power Delivery ladder: which PDO the charger is actually holding, what
/// the adapter is rated for, and how much of it turns into battery charge.
struct PDProfileQuadrant: View {
    let power: PowerTelemetry?
    let strings: BrimL10n
    @Environment(\.colorScheme) private var colorScheme

    private var adapter: PowerTelemetry.Adapter? { power?.adapter }
    private var profiles: [PDProfile] { adapter?.pdProfiles ?? [] }
    private var efficiency: Double? {
        guard let value = power?.calculations.adapterEfficiencyPercent, value > 0 else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(strings.t("USB-C PD Ladder", "USB-C PD 供电档位"))
                    .font(BrimText.cardTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                if let watts = adapter?.ratedWatts, watts > 0 {
                    Text("\(watts) W")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if profiles.isEmpty {
                Text(strings.t("No PD contract on this connection.", "当前连接没有 PD 协商档位。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 6) {
                    ForEach(profiles) { profile in
                        ladderStep(profile)
                    }
                }
                .frame(height: 62)

                HStack(spacing: 8) {
                    if let efficiency {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(strings.t("Efficiency", "转换效率"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("\(efficiency.formatted(.number.precision(.fractionLength(1))))%")
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                    }
                    if let loss = power?.calculations.efficiencyLossW {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(strings.t("Loss", "损耗"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("\(loss.formatted(.number.precision(.fractionLength(2)))) W")
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                    }
                    if let pmu = adapter?.pmuConfiguredMA, pmu > 0 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(strings.t("PMU limit", "PMU 上限"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("\(pmu.formatted()) mA")
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .brimGlassCard(cornerRadius: BrimGlass.dashboardCardCornerRadius,
                       horizontalPadding: 16, verticalPadding: 14)
    }

    private func ladderStep(_ profile: PDProfile) -> some View {
        let isActive = profile.active == true
        let tint = BrimPalette.sailing(for: colorScheme)
        let watts = "\(profile.watts)W"
        let volts = "\(profile.voltageV.formatted(.number.precision(.fractionLength(0...1))))V"
        let amps = "\(profile.maxCurrentA.formatted(.number.precision(.fractionLength(1))))A"
        let primary: Color = isActive ? Color.white : .primary
        let secondaryColor: Color = isActive ? Color.white.opacity(0.92) : Color.secondary
        let tertiaryColor: Color = isActive ? Color.white.opacity(0.80) : Color.secondary.opacity(0.8)
        let fill: Color = isActive ? tint : BrimGlass.insetFill(for: colorScheme)
        return VStack(spacing: 3) {
            Text(watts)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(volts)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(secondaryColor)
            Text(amps)
                .font(.system(size: 9, weight: .regular))
                .foregroundStyle(tertiaryColor)
        }
        .monospacedDigit()
        .foregroundStyle(primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fill)
        }
        .overlay {
            if !isActive {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(profile.watts) W \(profile.voltageV) V")
        .accessibilityValue(isActive ? strings.t("Active", "当前档位") : strings.t("Available", "可用档位"))
    }
}

/// A 1 pt dashed rule marking the pack average, shared by every cell column.
private struct DashedMeanLine: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: geometry.size.width, y: 0))
            }
            .stroke(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        }
        .frame(height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
