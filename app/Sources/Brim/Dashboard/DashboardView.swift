import BrimCore
import SwiftUI

enum DashboardRange: Hashable {
    case live
    case history(HistoryRange)

    static let options: [Self] = [.live] + HistoryRange.allCases.map(Self.history)

    func title(_ strings: BrimL10n) -> String {
        switch self {
        case .live: strings.t("Live", "实时")
        case .history(let range): range.rawValue
        }
    }
}

struct DashboardView: View {
    let store: BrimStore
    let preferences: AppPreferences

    @State private var selectedRange = DashboardRange.live
    @State private var liveSamples = LiveSampleBuffer()
    @State private var liveSnapshot: TelemetrySnapshot?
    @State private var lastHistory: HistoryQueryResult?
    @State private var refreshCount = 0
    @State private var finishedRequest: DashboardRequest?
    @State private var loadedActivityRefresh: Int?
    @State private var retryCount = 0
    @State private var waitingForStore = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct DashboardRequest: Equatable {
        let range: DashboardRange
        let refreshCount: Int
        let retryCount: Int
        let isConnected: Bool
    }

    init(store: BrimStore, preferences: AppPreferences) {
        self.store = store
        self.preferences = preferences
    }

    private var strings: BrimL10n { preferences.strings }
    private var snapshot: TelemetrySnapshot? {
        guard store.connection == .connected else { return store.snapshot }
        return (selectedRange == .live ? liveSnapshot : nil) ?? store.snapshot
    }

    private var history: HistoryQueryResult? {
        guard case .history(let range) = selectedRange, let history = store.history,
              history.range == range.rawValue else { return nil }
        return history
    }

    var body: some View {
        let request = DashboardRequest(
            range: selectedRange,
            refreshCount: refreshCount,
            retryCount: retryCount,
            isConnected: store.connection == .connected
        )
        let isLoading = request.isConnected && request != finishedRequest

        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summaryStrip(compact: geometry.size.width < 680)
                    if let power = snapshot?.power {
                        DashboardPowerBudgetCard(power: power, state: snapshot?.state, strings: strings)
                    }
                    historyContent(isLoading: isLoading, columns: geometry.size.width < 760 ? 1 : 2)
                    DashboardActivityCard(
                        events: request.isConnected ? store.recentEvents : [],
                        isConnected: request.isConnected,
                        isLoading: isLoading && loadedActivityRefresh != request.refreshCount,
                        strings: strings
                    )
                    DashboardHardwareCard(
                        snapshot: snapshot,
                        lowPowerStatus: store.lowPowerStatus,
                        strings: strings
                    )
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentMargins(.top, 58, for: .scrollContent)
            .brimSoftTopScrollEdge()
            .overlay(alignment: .top) {
                floatingToolbar(isConnected: request.isConnected, isLoading: isLoading)
            }
        }
        .task(id: request) { await loadDashboard(request) }
        .task(id: request.isConnected && selectedRange == .live) {
            await sampleLive(active: request.isConnected && selectedRange == .live)
        }
        .onChange(of: waitingForStore && !store.isPerformingAction) { _, canLoad in
            if canLoad {
                waitingForStore = false
                retryCount += 1
            }
        }
    }

    private var headerSubtitle: String? {
        guard let state = snapshot?.state else { return nil }
        let mode = state.presentation(
            battery: snapshot?.power?.battery,
            hasCalibration: snapshot?.activeCalibration != nil,
            strings: strings
        ).title
        if let charge = state.currentCharge {
            return "\(charge)% · \(mode)"
        }
        return mode
    }

    private func floatingToolbar(isConnected: Bool, isLoading: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                BrimGlyphMark(size: 14)
                Text(strings.t("Battery Analytics", "电池分析"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle = headerSubtitle, !subtitle.isEmpty {
                    Text("·")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .brimNumericTransition(subtitle, reduceMotion: reduceMotion)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .brimFloatingGlassCapsule()
            .padding(.leading, BrimGlass.trafficLightInset)

            Spacer(minLength: 8)

            rangePicker
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .brimFloatingGlassCapsule()

            Spacer(minLength: 8)

            BrimGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .frame(width: 28, height: 28)
                            .brimFloatingGlassCircle()
                            .accessibilityLabel(strings.dashboard.loading)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                    }
                    BrimChromeIconButton(
                        symbol: "arrow.clockwise",
                        help: strings.t("Refresh", "刷新"),
                        size: 28
                    ) {
                        if isConnected && !isLoading { refreshCount += 1 }
                    }
                    .disabled(!isConnected || isLoading)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: isLoading)
            .padding(.trailing, 16)
        }
        .frame(height: 52)
        .background {
            Color.clear
                .overlay {
                    WindowTitleDragArea().allowsHitTesting(true)
                }
        }
    }

    private var rangePicker: some View {
        Picker(strings.dashboard.history, selection: $selectedRange) {
            ForEach(DashboardRange.options, id: \.self) { range in
                Text(range.title(strings))
                    .monospacedDigit()
                    .tag(range)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.regular)
        .fixedSize()
        .accessibilityLabel(strings.dashboard.history)
    }

    private func loadDashboard(_ request: DashboardRequest) async {
        guard !Task.isCancelled else { return }
        waitingForStore = false
        guard request.isConnected else {
            loadedActivityRefresh = nil
            finishedRequest = nil
            return
        }
        guard store.connection == .connected else { return }
        guard !store.isPerformingAction else {
            waitingForStore = true
            return
        }
        if loadedActivityRefresh != request.refreshCount {
            await store.loadRecentEvents(limit: 30)
            guard !Task.isCancelled else { return }
            loadedActivityRefresh = request.refreshCount
        }
        if case .history(let range) = request.range {
            await store.loadHistory(range: range)
            guard !Task.isCancelled else { return }
            if let loaded = store.history, loaded.range == range.rawValue {
                lastHistory = loaded
            }
        }
        finishedRequest = request
    }

    private func sampleLive(active: Bool) async {
        guard !Task.isCancelled else { return }
        liveSamples = LiveSampleBuffer()
        liveSnapshot = nil
        guard active else { return }

        appendLiveSample(from: store.snapshot)
        let client = DaemonClient(socketPath: store.socketPath)
        let clock = ContinuousClock()
        var nextSample = clock.now + .seconds(2)
        while !Task.isCancelled && store.connection == .connected {
            do {
                try await clock.sleep(until: nextSample)
                // Power and temperature can change without a state event.
                let latest = try await client.fetchTelemetry()
                try Task.checkCancellation()
                liveSnapshot = latest
                appendLiveSample(from: latest)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                liveSnapshot = nil
                appendLiveSample(from: store.snapshot)
            }
            nextSample += .seconds(2)
            if nextSample <= clock.now { nextSample = clock.now + .seconds(2) }
        }
    }

    private func appendLiveSample(from snapshot: TelemetrySnapshot?) {
        let state = snapshot?.state
        let battery = snapshot?.power?.battery
        let power = snapshot?.power?.calculations
        guard let charge = state?.currentCharge ?? battery?.systemChargePercent else { return }
        liveSamples.append(HistorySample(
            ts: Int64(Date.now.timeIntervalSince1970),
            charge: charge,
            rawCharge: battery?.rawChargePercent,
            temperatureC: battery?.temperatureC ?? state?.batteryTemperatureC,
            acPower: power?.acPower ?? 0,
            batteryPower: power?.batteryPower ?? 0,
            systemPower: power?.systemPower ?? 0,
            health: power.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil },
            cycleCount: battery?.cycleCount,
            upperLimit: state?.upperLimit,
            state: state?.statusMode?.rawValue
        ))
    }

    @ViewBuilder
    private func historyContent(isLoading: Bool, columns: Int) -> some View {
        let activeHistory = history ?? (isLoading ? lastHistory : nil)
        let samples = selectedRange == .live && store.connection == .connected
            ? liveSamples.chronological
            : activeHistory?.samples ?? []
        let chartLoading = selectedRange != .live && isLoading && history == nil
        let emptyMessage: String? = if store.connection != .connected {
            strings.t("Connect to the Brim daemon to view battery readings.", "连接 Brim 守护进程以查看电池读数。")
        } else if selectedRange == .live {
            strings.t("Waiting for live readings…", "正在等待实时读数…")
        } else if !chartLoading && history == nil {
            strings.t("Couldn’t load history for this range.", "无法加载该时间范围的历史记录。")
        } else {
            nil
        }
        let battery = snapshot?.power?.battery
        let liveHealth = snapshot?.power?.calculations.healthByMaxCapacity
        let liveCapacity = DashboardValue.capacityPair(battery?.maxCapacity, battery?.designCapacity)

        DashboardCharts(
            samples: samples,
            from: selectedRange == .live ? nil : activeHistory?.from,
            to: selectedRange == .live ? nil : activeHistory?.to,
            range: selectedRange,
            columns: columns,
            isLoading: chartLoading,
            emptyMessage: emptyMessage,
            currentLimit: snapshot?.state?.upperLimit,
            liveHealthPercent: liveHealth.flatMap { $0 > 0 ? $0 : nil },
            liveCapacityDetail: liveCapacity,
            config: snapshot?.state?.config,
            temperatureUnit: preferences.temperatureUnit,
            strings: strings,
            onSwitchToHistory: { selectedRange = .history(.thirtyDays) }
        )
    }

    private func summaryStrip(compact: Bool) -> some View {
        let battery = snapshot?.power?.battery
        let calculations = snapshot?.power?.calculations
        let summary = history.flatMap { $0.summary.count > 0 ? $0.summary : nil }
        let isLive = selectedRange == .live
        let unit = preferences.temperatureUnit
        let maxHealth = calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil }
        let charge = snapshot?.state?.currentCharge ?? battery?.systemChargePercent
        let limit = snapshot?.state?.upperLimit
        let chargeSpread = summary.map { "\($0.minCharge)–\($0.maxCharge)%" } ?? DashboardValue.unavailable

        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: compact ? 2 : 4),
            spacing: 12
        ) {
            DashboardStat(
                title: strings.dashboard.health,
                symbol: "heart.fill",
                tint: Color(red: 0.20, green: 0.82, blue: 0.56),
                value: DashboardValue.percent(maxHealth),
                firstDetail: "\(strings.t("Nominal", "标称")) \(DashboardValue.percent(calculations?.healthByNominalCapacity))",
                secondDetail: DashboardValue.capacityPair(battery?.maxCapacity, battery?.designCapacity)
            )
            DashboardStat(
                title: strings.dashboard.cycleCount,
                symbol: "arrow.triangle.2.circlepath",
                tint: Color(red: 0.30, green: 0.64, blue: 0.98),
                value: DashboardValue.number(battery?.cycleCount),
                firstDetail: DashboardValue.temperature(battery?.temperatureC ?? snapshot?.state?.batteryTemperatureC, unit: unit),
                secondDetail: isLive ? nil
                    : "\(strings.t("Peak", "最高")) \(DashboardValue.temperature(summary?.maxTempC, unit: unit))"
            )
            DashboardStat(
                title: strings.t("Charge Level", "当前电量"),
                symbol: "battery.75percent",
                tint: Color(red: 0.22, green: 0.78, blue: 0.82),
                value: DashboardValue.percent(charge),
                firstDetail: "\(strings.dashboard.chargeLimit) \(DashboardValue.percent(limit))",
                secondDetail: isLive
                    ? battery?.rawChargePercent.map {
                        "\(strings.t("Hardware", "硬件")) \($0.formatted(.number.precision(.fractionLength(1))))%"
                    }
                    : "\(strings.t("Range", "区间")) \(chargeSpread)"
            )
            DashboardStat(
                title: strings.t("System Power", "系统功耗"),
                symbol: "bolt.fill",
                tint: .orange,
                value: DashboardValue.reading(calculations?.systemPower, unit: "W"),
                firstDetail: isLive
                    ? "\(strings.dashboard.acPower) \(DashboardValue.reading(calculations?.acPower, unit: "W"))"
                    : "\(strings.t("Avg", "平均")) \(DashboardValue.reading(summary?.avgSystemPower, unit: "W"))",
                secondDetail: isLive
                    ? "\(strings.dashboard.batteryPower) \(DashboardValue.reading(calculations?.batteryPower, unit: "W"))"
                    : "\(strings.t("Peak AC", "电源峰值")) \(DashboardValue.reading(summary?.maxACPower, unit: "W"))"
            )
        }
    }
}

private struct LiveSampleBuffer {
    private static let capacity = 150
    private var samples: [HistorySample] = []
    private var nextIndex = 0

    var chronological: [HistorySample] {
        guard samples.count == Self.capacity, nextIndex != 0 else { return samples }
        return Array(samples[nextIndex...]) + samples[..<nextIndex]
    }

    mutating func append(_ sample: HistorySample) {
        if !samples.isEmpty {
            let lastIndex = samples.count < Self.capacity
                ? samples.count - 1 : (nextIndex + Self.capacity - 1) % Self.capacity
            if sample.ts == samples[lastIndex].ts {
                samples[lastIndex] = sample
                return
            }
            if sample.ts < samples[lastIndex].ts {
                samples.removeAll(keepingCapacity: true)
                nextIndex = 0
            }
        }
        if samples.count < Self.capacity {
            samples.append(sample)
        } else {
            samples[nextIndex] = sample
            nextIndex = (nextIndex + 1) % Self.capacity
        }
    }
}

private struct DashboardStat: View {
    let title: String
    let symbol: String
    let tint: Color
    let value: String
    let firstDetail: String
    let secondDetail: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .tracking(-0.6)
                .brimNumericTransition(value, reduceMotion: reduceMotion)
            VStack(alignment: .leading, spacing: 2) {
                Text(firstDetail)
                if let secondDetail {
                    Text(secondDetail)
                }
            }
            .frame(height: 29, alignment: .topLeading)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .brimGlassCard(horizontalPadding: 14, verticalPadding: 12, elevated: true)
        .accessibilityElement(children: .combine)
    }
}

enum DashboardValue {
    static let unavailable = "—"

    static func number(_ value: Int?) -> String { value?.formatted() ?? unavailable }
    static func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? unavailable }
    static func capacity(_ value: Int?) -> String { value.map { "\($0.formatted()) mAh" } ?? unavailable }

    static func capacityPair(_ maximum: Int?, _ design: Int?) -> String {
        guard maximum != nil || design != nil else { return unavailable }
        return "\(number(maximum)) / \(number(design)) mAh"
    }

    static func temperature(_ value: Double?, unit: TemperatureUnit) -> String {
        value.map(unit.format) ?? unavailable
    }

    static func reading(_ value: Double?, unit: String, digits: Int = 1) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(digits)))) \(unit)" } ?? unavailable
    }
}

extension View {
    func dashboardSurface() -> some View {
        brimGlassCard(horizontalPadding: 14, verticalPadding: 12)
    }
}
