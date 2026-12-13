import BrimCore
import Charts
import SwiftUI

struct DashboardCharts: View {
    let samples: [HistorySample]
    let from: Int64?
    let to: Int64?
    let range: DashboardRange
    let columns: Int
    let isLoading: Bool
    let emptyMessage: String?
    let onRetry: (() -> Void)?
    let currentLimit: Int?
    let liveBattery: PowerTelemetry.Battery?
    let livePower: PowerTelemetry?
    let pairedActivity: DashboardActivityCard?
    let config: DaemonConfig?
    let temperatureUnit: TemperatureUnit
    let strings: BrimL10n

    var body: some View {
        let samples = range == .live ? self.samples : self.samples.sorted { $0.ts < $1.ts }
        let nowTs = Int64(Date.now.timeIntervalSince1970)
        let start = samples.isEmpty ? (from ?? nowTs - 60) : min(from ?? .max, samples.first?.ts ?? nowTs)
        let end = samples.isEmpty ? (to ?? nowTs) : max(to ?? .min, samples.last?.ts ?? start)
        let liveStart = if samples.count >= 2, let first = samples.first, first.ts < end {
            first.ts
        } else {
            end - 10
        }
        let startDate = Date(timeIntervalSince1970: TimeInterval(range == .live ? liveStart : start))
        let endDate = Date(timeIntervalSince1970: TimeInterval(range == .live ? end : max(start + 60, end)))
        let time = startDate...endDate

        VStack(spacing: 14) {
            if columns > 1 {
                HStack(alignment: .top, spacing: 14) {
                    chargeChart(samples, time: time)
                        .frame(minWidth: 0, maxWidth: .infinity)
                    powerChart(samples, time: time)
                        .frame(minWidth: 0, maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 14) {
                    temperatureChart(samples, time: time)
                        .frame(minWidth: 0, maxWidth: .infinity)
                    if range == .live {
                        CellBalanceQuadrant(battery: liveBattery, strings: strings, fillsRow: true)
                            .frame(minWidth: 0, maxWidth: .infinity)
                    } else {
                        healthChart(samples, time: time)
                            .frame(minWidth: 0, maxWidth: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                chargeChart(samples, time: time)
                powerChart(samples, time: time)
                temperatureChart(samples, time: time)
                if range == .live {
                    CellBalanceQuadrant(battery: liveBattery, strings: strings)
                } else {
                    healthChart(samples, time: time)
                }
            }
            if range == .live {
                if let pairedActivity {
                    HStack(alignment: .top, spacing: 14) {
                        PDProfileQuadrant(power: livePower, strings: strings, fillsRow: true)
                            .frame(minWidth: 0, maxWidth: .infinity)
                        pairedActivity
                            .frame(minWidth: 0, maxWidth: .infinity)
                    }
                    // Use the taller card's ideal height to size both card surfaces.
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    PDProfileQuadrant(power: livePower, strings: strings)
                }
            }
        }
    }

    private func chargeChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let title = strings.t("Charge & Limit", "电量与充电上限")
        let charge = strings.t("Charge", "电量")
        let raw = strings.t("Hardware", "硬件电量")
        let limit = strings.t("Recorded Limit", "记录上限")
        let reference = currentLimit ?? samples.reversed().compactMap(\.upperLimit).first
        let referenceLabel = currentLimit == nil ? strings.t("Latest Limit", "最近上限") : strings.t("Limit", "上限")
        let rawSamples = samples.filter { $0.rawCharge != nil }
        let limitSamples = samples.filter { $0.upperLimit != nil }
        let showRecorded = limitSamples.contains { $0.upperLimit != reference }
        let limitColor: Color = .orange
        let referenceColor: Color = showRecorded ? .secondary : limitColor
        let chargeColor = Color(red: 0.22, green: 0.78, blue: 0.84)

        return DashboardHistoryChart(
            title: title,
            samples: samples,
            time: time,
            range: range,
            yDomain: 0...100,
            unit: "%",
            focusValue: { Double($0.charge) },
            isLoading: isLoading,
            emptyMessage: emptyMessage,
            onRetry: onRetry,
            strings: strings
        ) { sample in
            DashboardChartReading(charge, DashboardValue.percent(sample.charge), color: chargeColor)
            if !rawSamples.isEmpty {
                DashboardChartReading(
                    raw,
                    sample.rawCharge.map { "\($0.formatted(.number.precision(.fractionLength(1))))%" } ?? DashboardValue.unavailable,
                    color: .secondary
                )
            }
            if let reference {
                DashboardChartReading(referenceLabel, DashboardValue.percent(reference), color: referenceColor)
            }
            if showRecorded {
                DashboardChartReading(limit, DashboardValue.percent(sample.upperLimit), color: limitColor)
            }
        } marks: {
            ForEach(samples) { sample in
                AreaMark(x: .value(timeLabel, sample.date), y: .value(charge, Double(sample.charge)))
                    .foregroundStyle(
                        .linearGradient(
                            colors: [chargeColor.opacity(0.15), chargeColor.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            ForEach(rawSamples) { sample in
                if let value = sample.rawCharge {
                    LineMark(x: .value(timeLabel, sample.date), y: .value(raw, value), series: .value("Series", raw))
                        .foregroundStyle(Color.secondary.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    if rawSamples.count == 1 {
                        PointMark(x: .value(timeLabel, sample.date), y: .value(raw, value))
                            .foregroundStyle(Color.secondary)
                            .symbolSize(28)
                    }
                }
            }
            ForEach(samples) { sample in
                LineMark(
                    x: .value(timeLabel, sample.date),
                    y: .value(charge, Double(sample.charge)),
                    series: .value("Series", charge)
                )
                .foregroundStyle(chargeColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                if samples.count == 1 {
                    PointMark(x: .value(timeLabel, sample.date), y: .value(charge, Double(sample.charge)))
                        .foregroundStyle(chargeColor)
                        .symbolSize(36)
                }
            }
            if let reference {
                RuleMark(y: .value(referenceLabel, Double(reference)))
                    .foregroundStyle(referenceColor.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
            if showRecorded {
                ForEach(limitSamples) { sample in
                    if let value = sample.upperLimit {
                        LineMark(
                            x: .value(timeLabel, sample.date),
                            y: .value(limit, Double(value)),
                            series: .value("Series", limit)
                        )
                        .foregroundStyle(limitColor)
                        .interpolationMethod(.stepEnd)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    }
                }
            }
        }
    }

    private func powerChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let series = [
            PowerSeries(title: strings.dashboard.systemPower, color: Color(red: 0.30, green: 0.64, blue: 0.98), dash: [], value: \.systemPower),
            PowerSeries(title: strings.dashboard.batteryPower, color: Color(red: 0.20, green: 0.82, blue: 0.52), dash: [2, 3], value: \.batteryPower),
            PowerSeries(title: strings.dashboard.acPower, color: .orange, dash: [5, 4], value: \.acPower),
        ]
        let domain = paddedDomain(
            [0] + samples.flatMap { sample in series.map { sample[keyPath: $0.value] } },
            minimumPadding: 1.5
        )

        return DashboardHistoryChart(
            title: strings.t("Power Flow History", "功率流向历史"),
            samples: samples,
            time: time,
            range: range,
            yDomain: domain,
            unit: "W",
            focusValue: { $0.systemPower },
            isLoading: isLoading,
            emptyMessage: emptyMessage,
            onRetry: onRetry,
            strings: strings
        ) { sample in
            ForEach(series, id: \.title) { trace in
                DashboardChartReading(
                    trace.title,
                    DashboardValue.reading(sample[keyPath: trace.value], unit: "W", digits: 1),
                    color: trace.color
                )
            }
        } marks: {
            RuleMark(y: .value(strings.t("Zero Power", "零功率"), 0.0))
                .foregroundStyle(Color.secondary.opacity(0.38))
            ForEach(series, id: \.title) { trace in
                ForEach(samples) { sample in
                    let power = sample[keyPath: trace.value]
                    LineMark(
                        x: .value(timeLabel, sample.date),
                        y: .value(trace.title, power),
                        series: .value("Series", trace.title)
                    )
                    .foregroundStyle(trace.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, dash: trace.dash))
                    if samples.count == 1 {
                        PointMark(x: .value(timeLabel, sample.date), y: .value(trace.title, power))
                            .foregroundStyle(trace.color)
                            .symbolSize(30)
                    }
                }
            }
        }
    }

    private func temperatureChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let temperature = strings.t("Temperature", "温度")
        let thresholdLabel = strings.status.heatProtection
        let threshold = config?.heatProtectionEnabled == true ? config?.heatProtectionThresholdC : nil
        let readings = samples.filter { $0.temperatureC != nil }
        let celsius = readings.compactMap(\.temperatureC) + [threshold].compactMap { $0 }
        let domain = paddedDomain(
            celsius.map(temperatureUnit.value(fromCelsius:)),
            minimumPadding: temperatureUnit == .celsius ? 1.5 : 3.0
        )

        return DashboardHistoryChart(
            title: strings.dashboard.temperature,
            samples: readings,
            time: time,
            range: range,
            yDomain: domain,
            unit: temperatureUnit.symbol,
            focusValue: { $0.temperatureC.map(temperatureUnit.value(fromCelsius:)) },
            isLoading: isLoading,
            emptyMessage: emptyMessage,
            onRetry: onRetry,
            strings: strings
        ) { sample in
            DashboardChartReading(temperature, DashboardValue.temperature(sample.temperatureC, unit: temperatureUnit), color: .orange)
            if let threshold {
                DashboardChartReading(thresholdLabel, temperatureUnit.format(threshold), color: .red)
            }
        } marks: {
            ForEach(readings) { sample in
                if let celsius = sample.temperatureC {
                    let value = temperatureUnit.value(fromCelsius: celsius)
                    AreaMark(
                        x: .value(timeLabel, sample.date),
                        yStart: .value(temperature, domain.lowerBound),
                        yEnd: .value(temperature, value)
                    )
                    .foregroundStyle(
                        .linearGradient(
                            colors: [.orange.opacity(0.16), .orange.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .alignsMarkStylesWithPlotArea()
                    LineMark(x: .value(timeLabel, sample.date), y: .value(temperature, value))
                        .foregroundStyle(Color.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
                    if readings.count == 1 {
                        PointMark(x: .value(timeLabel, sample.date), y: .value(temperature, value))
                            .foregroundStyle(Color.orange)
                            .symbolSize(34)
                    }
                }
            }
            if let threshold {
                RuleMark(y: .value(thresholdLabel, temperatureUnit.value(fromCelsius: threshold)))
                    .foregroundStyle(Color.red.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
        }
    }

    private func healthChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let health = strings.dashboard.health
        let readings = samples.filter { $0.health != nil }
        let domain = paddedDomain(readings.compactMap(\.health).map(Double.init), minimumPadding: 2)
        let healthColor = Color(red: 0.20, green: 0.82, blue: 0.56)

        return DashboardHistoryChart(
            title: strings.t("Health & Capacity Trend", "健康度与容量趋势"),
            samples: readings,
            time: time,
            range: range,
            yDomain: domain,
            unit: "%",
            focusValue: { $0.health.map(Double.init) },
            isLoading: isLoading,
            emptyMessage: emptyMessage,
            onRetry: onRetry,
            strings: strings
        ) { sample in
            DashboardChartReading(health, DashboardValue.percent(sample.health), color: healthColor)
        } marks: {
            ForEach(readings) { sample in
                if let healthPercent = sample.health {
                    let value = Double(healthPercent)
                    LineMark(x: .value(timeLabel, sample.date), y: .value(health, value))
                        .foregroundStyle(healthColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
                    PointMark(x: .value(timeLabel, sample.date), y: .value(health, value))
                        .foregroundStyle(healthColor)
                        .symbolSize(readings.count == 1 ? 34 : 14)
                }
            }
        }
    }

    private var timeLabel: String { strings.t("Time", "时间") }

    private func paddedDomain(_ values: [Double], minimumPadding: Double) -> ClosedRange<Double> {
        let minimum = values.min() ?? 0
        let maximum = values.max() ?? 0
        let padding = max((maximum - minimum) * 0.12, minimumPadding)
        return (minimum - padding)...(maximum + padding)
    }

    private struct PowerSeries {
        let title: String
        let color: Color
        let dash: [CGFloat]
        let value: KeyPath<HistorySample, Double>
    }
}

private struct DashboardHistoryChart<Readings: View, Marks: ChartContent>: View {
    let title: String
    let samples: [HistorySample]
    let time: ClosedRange<Date>
    let range: DashboardRange
    let yDomain: ClosedRange<Double>
    let unit: String
    let focusValue: (HistorySample) -> Double?
    let isLoading: Bool
    let emptyMessage: String?
    var onRetry: (() -> Void)? = nil
    let strings: BrimL10n
    @ViewBuilder let readings: (HistorySample) -> Readings
    @ChartContentBuilder let marks: () -> Marks

    @State private var selectedTimestamp: Int64?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedSample: HistorySample? { samples.first { $0.ts == selectedTimestamp } }

    private var dateLocale: Locale {
        strings.locale
    }

    private var tickFormat: Date.FormatStyle {
        switch range {
        case .history(.sevenDays), .history(.thirtyDays): .dateTime.month(.abbreviated).day().locale(dateLocale)
        default: .dateTime.hour().minute().locale(dateLocale)
        }
    }

    private func liveTime(_ date: Date) -> String {
        date.formatted(.verbatim(
            "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
            locale: dateLocale, timeZone: .current, calendar: .current
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if isLoading {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                        Text(strings.dashboard.loading)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                } else if let sample = selectedSample ?? samples.last {
                    Text(range == .live ? liveTime(sample.date)
                        : sample.date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(dateLocale)))
                        .font(.system(size: 10.5))
                        .foregroundStyle(selectedSample == nil ? Color.secondary : Color.primary)
                        .monospacedDigit()
                }
            }

            // Fixed-height legend slot so switching ranges never changes card height.
            HStack(spacing: 12) {
                if let sample = selectedSample ?? samples.last {
                    readings(sample)
                } else {
                    Text(DashboardValue.unavailable)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5))
            .monospacedDigit()
            .frame(minHeight: 16)

            // Fixed-height plot area with localized loading/empty overlay — zero layout jump.
            ZStack {
                if !samples.isEmpty {
                    plot
                        .opacity(isLoading ? 0.35 : 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isLoading)
                } else if isLoading {
                    VStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(strings.dashboard.loading)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    VStack(spacing: 5) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(emptyMessage ?? strings.t("No readings in this range yet.", "所选时间范围内暂无此指标记录。"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if let onRetry {
                            Button(strings.t("Retry", "重试"), action: onRetry)
                                .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !isLoading && samples.count == 1 {
                    VStack {
                        Text(range == .live
                            ? strings.t("Collecting every 2s…", "每 2 秒自动采集…")
                            : strings.t("Collecting history every minute…", "每分钟记录一次，曲线将随数据累积展开"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        Spacer()
                    }
                    .padding(.top, 4)
                    .allowsHitTesting(false)
                }
            }
            .frame(height: 162)
        }
        .brimGlassCard(cornerRadius: 18, horizontalPadding: 16, verticalPadding: 14)
        .onChange(of: range) { selectedTimestamp = nil }
    }

    private var plot: some View {
        Chart {
            marks()
            if let selectedSample {
                let selectedTime = strings.t("Selected Time", "所选时间")
                RuleMark(x: .value(selectedTime, selectedSample.date))
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .accessibilityHidden(true)
                if let value = focusValue(selectedSample) {
                    PointMark(x: .value(selectedTime, selectedSample.date), y: .value(title, value))
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .symbolSize(30)
                        .accessibilityHidden(true)
                }
            }
        }
        .chartPlotStyle { plot in
            plot.background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .chartXScale(domain: time, range: .plotDimension(startPadding: 4, endPadding: 6))
        .chartYScale(domain: yDomain, range: .plotDimension(padding: 6))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { tick in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel(collisionResolution: .greedy) {
                    if let date = tick.as(Date.self) {
                        Text(range == .live ? liveTime(date) : date.formatted(tickFormat))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { tick in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel {
                    if let value = tick.as(Double.self) {
                        let number = value.formatted(.number.precision(.fractionLength(0...1)).locale(dateLocale))
                        Text(unit == "%" ? "\(number)%" : "\(number) \(unit)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                let date: Date? = proxy.value(atX: point.x)
                                selectedTimestamp = date.flatMap(nearestTimestamp(to:))
                            case .ended:
                                selectedTimestamp = nil
                            }
                        }
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func nearestTimestamp(to date: Date) -> Int64? {
        let target = date.timeIntervalSince1970
        return samples.min { abs(Double($0.ts) - target) < abs(Double($1.ts) - target) }?.ts
    }
}

private struct DashboardChartReading: View {
    let label: String
    let value: String
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ label: String, _ value: String, color: Color) {
        self.label = label
        self.value = value
        self.color = color
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(label).foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.semibold)
                .brimNumericTransition(value, reduceMotion: reduceMotion)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .accessibilityElement(children: .combine)
    }
}

private extension HistorySample {
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
}
