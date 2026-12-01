import BrimCore
import Charts
import SwiftUI

struct DashboardCharts: View {
    let history: HistoryQueryResult
    let range: HistoryRange
    let columns: Int
    let currentLimit: Int?
    let config: DaemonConfig?
    let temperatureUnit: TemperatureUnit
    let strings: BrimL10n

    var body: some View {
        let samples = history.samples.sorted { $0.ts < $1.ts }
        let start = Date(timeIntervalSince1970: TimeInterval(min(history.from, samples.first?.ts ?? history.from)))
        let end = Date(timeIntervalSince1970: TimeInterval(max(history.to, samples.last?.ts ?? history.to)))
        let time = start...max(start.addingTimeInterval(60), end)

        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            chargeChart(samples, time: time)
            powerChart(samples, time: time)
            temperatureChart(samples, time: time)
            healthChart(samples, time: time)
        }
    }

    private func chargeChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let title = strings.t("Charge & Limit", "电量与充电上限")
        let charge = strings.t("Charge", "电量")
        let raw = strings.t("Raw Charge", "原始电量")
        let limit = strings.t("Recorded Limit", "记录上限")
        let reference = currentLimit ?? samples.reversed().compactMap(\.upperLimit).first
        let referenceLabel = currentLimit == nil ? strings.t("Latest Limit", "最近上限") : strings.t("Current Limit", "当前上限")
        let rawSamples = samples.filter { $0.rawCharge != nil }
        let limitSamples = samples.filter { $0.upperLimit != nil }
        let showRecorded = limitSamples.contains { $0.upperLimit != reference }
        let limitColor: Color = .orange
        let referenceColor: Color = showRecorded ? .secondary : limitColor

        return DashboardHistoryChart(title: title, samples: samples, time: time, range: range,
                                     yDomain: 0...100, unit: "%", strings: strings) { sample in
            DashboardChartReading(charge, DashboardValue.percent(sample.charge), color: .blue)
            if !rawSamples.isEmpty {
                DashboardChartReading(raw, sample.rawCharge.map {
                    "\($0.formatted(.number.precision(.fractionLength(0...2))))%"
                } ?? DashboardValue.unavailable, color: .secondary)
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
                    .foregroundStyle(Color.blue.opacity(0.12))
            }
            ForEach(rawSamples) { sample in
                if let value = sample.rawCharge {
                    LineMark(x: .value(timeLabel, sample.date), y: .value(raw, value), series: .value("Series", raw))
                        .foregroundStyle(Color.secondary.opacity(0.75))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    if rawSamples.count == 1 {
                        PointMark(x: .value(timeLabel, sample.date), y: .value(raw, value))
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
            ForEach(samples) { sample in
                LineMark(x: .value(timeLabel, sample.date), y: .value(charge, Double(sample.charge)),
                         series: .value("Series", charge))
                    .foregroundStyle(Color.blue)
                if samples.count == 1 {
                    PointMark(x: .value(timeLabel, sample.date), y: .value(charge, Double(sample.charge)))
                        .foregroundStyle(Color.blue)
                }
            }
            if let reference {
                RuleMark(y: .value(referenceLabel, Double(reference)))
                    .foregroundStyle(referenceColor)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
            if showRecorded {
                ForEach(limitSamples) { sample in
                    if let value = sample.upperLimit {
                        LineMark(x: .value(timeLabel, sample.date), y: .value(limit, Double(value)), series: .value("Series", limit))
                            .foregroundStyle(limitColor)
                            .interpolationMethod(.stepEnd)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        if limitSamples.count == 1 {
                            PointMark(x: .value(timeLabel, sample.date), y: .value(limit, Double(value)))
                                .foregroundStyle(limitColor)
                        }
                    }
                }
            }
        }
    }

    private func powerChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let series = [
            PowerSeries(title: strings.dashboard.acPower, color: .cyan, dash: [6, 3], value: \.acPower),
            PowerSeries(title: strings.dashboard.systemPower, color: .blue, dash: [], value: \.systemPower),
            PowerSeries(title: strings.dashboard.batteryPower, color: .green, dash: [2, 3], value: \.batteryPower),
        ]
        let domain = paddedDomain([0] + samples.flatMap { sample in series.map { sample[keyPath: $0.value] } },
                                  minimumPadding: 1)

        return DashboardHistoryChart(title: strings.t("Power Flow History", "功率流向历史"), samples: samples, time: time,
                                     range: range, yDomain: domain, unit: "W", strings: strings) { sample in
            ForEach(series, id: \.title) { trace in
                DashboardChartReading(trace.title, DashboardValue.reading(sample[keyPath: trace.value], unit: "W", digits: 2),
                                      color: trace.color)
            }
        } marks: {
            RuleMark(y: .value(strings.t("Zero Power", "零功率"), 0.0))
                .foregroundStyle(Color.secondary.opacity(0.55))
            ForEach(series, id: \.title) { trace in
                ForEach(samples) { sample in
                    let power = sample[keyPath: trace.value]
                    LineMark(x: .value(timeLabel, sample.date), y: .value(trace.title, power),
                             series: .value("Series", trace.title))
                        .foregroundStyle(trace.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.7, dash: trace.dash))
                    if samples.count == 1 {
                        PointMark(x: .value(timeLabel, sample.date), y: .value(trace.title, power))
                            .foregroundStyle(trace.color)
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
        let domain = paddedDomain(celsius.map(temperatureUnit.value(fromCelsius:)),
                                  minimumPadding: temperatureUnit == .celsius ? 1 : 2)

        return DashboardHistoryChart(title: strings.dashboard.temperature, samples: readings, time: time, range: range,
                                     yDomain: domain, unit: temperatureUnit.symbol, strings: strings) { sample in
            DashboardChartReading(temperature, DashboardValue.temperature(sample.temperatureC, unit: temperatureUnit), color: .orange)
            if let threshold {
                DashboardChartReading(thresholdLabel, temperatureUnit.format(threshold), color: .red)
            }
        } marks: {
            ForEach(readings) { sample in
                if let celsius = sample.temperatureC {
                    let value = temperatureUnit.value(fromCelsius: celsius)
                    AreaMark(x: .value(timeLabel, sample.date), yStart: .value(temperature, domain.lowerBound),
                             yEnd: .value(temperature, value))
                        .foregroundStyle(.linearGradient(colors: [.orange.opacity(0.24), .orange.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                        .alignsMarkStylesWithPlotArea()
                    LineMark(x: .value(timeLabel, sample.date), y: .value(temperature, value))
                        .foregroundStyle(Color.orange)
                    if readings.count == 1 {
                        PointMark(x: .value(timeLabel, sample.date), y: .value(temperature, value))
                            .foregroundStyle(Color.orange)
                    }
                }
            }
            if let threshold {
                RuleMark(y: .value(thresholdLabel, temperatureUnit.value(fromCelsius: threshold)))
                    .foregroundStyle(Color.red)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
        }
    }

    private func healthChart(_ samples: [HistorySample], time: ClosedRange<Date>) -> some View {
        let health = strings.dashboard.health
        let readings = samples.filter { $0.health != nil }
        let domain = paddedDomain(readings.compactMap(\.health).map(Double.init), minimumPadding: 2)

        return DashboardHistoryChart(title: strings.t("Health & Capacity Trend", "健康度与容量趋势"), samples: readings,
                                     time: time, range: range, yDomain: domain, unit: "%", strings: strings) { sample in
            DashboardChartReading(health, DashboardValue.percent(sample.health), color: .purple)
        } marks: {
            ForEach(readings) { sample in
                if let healthPercent = sample.health {
                    let value = Double(healthPercent)
                    LineMark(x: .value(timeLabel, sample.date), y: .value(health, value))
                        .foregroundStyle(Color.purple)
                    PointMark(x: .value(timeLabel, sample.date), y: .value(health, value))
                        .foregroundStyle(Color.purple)
                        .symbolSize(12)
                }
            }
        }
    }

    private var timeLabel: String { strings.t("Time", "时间") }

    private func paddedDomain(_ values: [Double], minimumPadding: Double) -> ClosedRange<Double> {
        let minimum = values.min() ?? 0
        let maximum = values.max() ?? 0
        let padding = max((maximum - minimum) * 0.08, minimumPadding)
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
    let range: HistoryRange
    let yDomain: ClosedRange<Double>
    let unit: String
    let strings: BrimL10n
    @ViewBuilder let readings: (HistorySample) -> Readings
    @ChartContentBuilder let marks: () -> Marks

    @State private var selectedTimestamp: Int64?

    private var selectedSample: HistorySample? { samples.first { $0.ts == selectedTimestamp } }

    private var dateLocale: Locale {
        strings.language == .system ? .current : Locale(identifier: strings.language.rawValue)
    }

    private var tickFormat: Date.FormatStyle {
        switch range {
        case .oneHour, .sixHours, .twentyFourHours: .dateTime.hour().minute().locale(dateLocale)
        case .sevenDays, .thirtyDays: .dateTime.month(.abbreviated).day().locale(dateLocale)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if let sample = selectedSample ?? samples.last {
                readout(for: sample)
                plot.frame(height: 150)
            } else {
                ContentUnavailableView(strings.dashboard.noData, systemImage: "chart.xyaxis.line",
                                       description: Text(strings.t("No readings for this metric in the selected range.",
                                                                   "所选时间范围内没有此项指标的记录。")))
                    .frame(height: 211)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
    }

    private func readout(for sample: HistorySample) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(sample.date, format: .dateTime.year().month(.abbreviated).day().hour().minute().second().locale(dateLocale))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 3) {
                readings(sample)
            }
            .frame(minHeight: 35, alignment: .topLeading)
        }
        .font(.caption)
        .monospacedDigit()
    }

    private var plot: some View {
        Chart {
            marks()
            if let selectedSample {
                RuleMark(x: .value(strings.t("Selected Time", "所选时间"), selectedSample.date))
                    .foregroundStyle(Color.primary.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: time, range: .plotDimension(padding: 4))
        .chartYScale(domain: yDomain, range: .plotDimension(padding: 4))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: tickFormat)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { tick in
                AxisGridLine()
                AxisValueLabel {
                    if let value = tick.as(Double.self) {
                        let number = value.formatted(.number.precision(.fractionLength(0...1)).locale(dateLocale))
                        Text(unit == "%" ? "\(number)%" : "\(number) \(unit)").monospacedDigit()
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

    init(_ label: String, _ value: String, color: Color) {
        self.label = label
        self.value = value
        self.color = color
    }

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 8, height: 2)
                .accessibilityHidden(true)
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

private extension HistorySample {
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
}
