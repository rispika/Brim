import BrimCore
import SwiftUI

struct DashboardView: View {
    let store: BrimStore
    let preferences: AppPreferences

    @State private var selectedRange = HistoryRange.twentyFourHours
    @State private var refreshCount = 0
    @State private var finishedRequest: HistoryRequest?
    @State private var waitingForStore = false

    private struct HistoryRequest: Equatable {
        let range: HistoryRange
        let refreshCount: Int
        let isConnected: Bool
    }

    init(store: BrimStore, preferences: AppPreferences) {
        self.store = store
        self.preferences = preferences
    }

    private var strings: BrimL10n { preferences.strings }

    private var history: HistoryQueryResult? {
        guard let history = store.history, history.range == selectedRange.rawValue else { return nil }
        return history
    }

    var body: some View {
        let request = HistoryRequest(range: selectedRange, refreshCount: refreshCount,
                                     isConnected: store.connection == .connected)
        let isLoading = request.isConnected && request != finishedRequest
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header(isLoading: isLoading, canRefresh: request.isConnected && !isLoading)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        summaryStrip(compact: geometry.size.width < 680)
                        historyContent(isLoading: isLoading, columns: geometry.size.width < 760 ? 1 : 2)
                        DashboardHardwareCard(snapshot: store.snapshot, lowPowerStatus: store.lowPowerStatus,
                                              strings: strings)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .task(id: request) { await loadHistory(request) }
        .onChange(of: waitingForStore && !store.isPerformingAction) { _, canLoad in
            if canLoad {
                waitingForStore = false
                refreshCount += 1
            }
        }
    }

    private func header(isLoading: Bool, canRefresh: Bool) -> some View {
        let title = Text(strings.t("Analytics Dashboard", "电池分析"))
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                title
                Spacer(minLength: 0)
                historyControls(isLoading: isLoading, canRefresh: canRefresh)
            }
            VStack(alignment: .leading, spacing: 10) {
                title
                historyControls(isLoading: isLoading, canRefresh: canRefresh)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(.bar)
    }

    private func historyControls(isLoading: Bool, canRefresh: Bool) -> some View {
        let refresh = strings.t("Refresh", "刷新")
        return HStack(spacing: 10) {
            Picker(strings.dashboard.history, selection: $selectedRange) {
                ForEach(HistoryRange.allCases, id: \.self) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            ZStack {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(strings.dashboard.loading)
                }
            }
            .frame(width: 16, height: 16)

            Button {
                refreshCount += 1
            } label: {
                Label(refresh, systemImage: "arrow.clockwise")
            }
            .disabled(!canRefresh)
            .help(refresh)
        }
    }

    private func loadHistory(_ request: HistoryRequest) async {
        guard !Task.isCancelled else { return }
        waitingForStore = false
        guard request.isConnected, store.connection == .connected else { return }
        finishedRequest = nil
        // BrimStore serializes history reads with other daemon actions.
        guard !store.isPerformingAction else {
            waitingForStore = true
            return
        }
        await store.loadHistory(range: request.range)
        if !Task.isCancelled { finishedRequest = request }
    }

    @ViewBuilder
    private func historyContent(isLoading: Bool, columns: Int) -> some View {
        if let history, !history.samples.isEmpty {
            DashboardCharts(history: history, range: selectedRange, columns: columns,
                            currentLimit: store.snapshot?.state?.upperLimit,
                            config: store.snapshot?.state?.config, temperatureUnit: preferences.temperatureUnit,
                            strings: strings)
                .id(selectedRange)
        } else if isLoading {
            historyStatus(strings.dashboard.loading, icon: "clock", detail: nil)
        } else if store.connection != .connected {
            historyStatus(strings.dashboard.history, icon: "chart.xyaxis.line",
                          detail: strings.t("Connect to the Brim daemon to load battery history.",
                                            "连接 Brim 守护进程以加载电池历史。"))
        } else if history == nil {
            historyStatus(strings.t("Couldn’t Load History", "无法加载历史记录"),
                          icon: "exclamationmark.circle", detail: nil)
        } else {
            historyStatus(strings.dashboard.noData, icon: "chart.xyaxis.line",
                          detail: strings.t("No battery readings were recorded in this range.",
                                            "此时间范围内没有电池记录。"))
        }
    }

    private func historyStatus(_ title: String, icon: String, detail: String?) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            if let detail {
                Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 156)
        .dashboardSurface()
    }

    private func summaryStrip(compact: Bool) -> some View {
        let snapshot = store.snapshot
        let battery = snapshot?.power?.battery
        let calculations = snapshot?.power?.calculations
        let summary = history.flatMap { $0.summary.count > 0 ? $0.summary : nil }
        let unit = preferences.temperatureUnit
        let maxHealth = calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil }
        let charge = snapshot?.state?.currentCharge ?? battery?.systemChargePercent
        let limit = snapshot?.state?.upperLimit
        let chargeSpread = summary.map { "\($0.minCharge)–\($0.maxCharge)%" } ?? DashboardValue.unavailable

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
                                       count: compact ? 2 : 4), spacing: 10) {
            DashboardStat(title: strings.dashboard.health, value: DashboardValue.percent(maxHealth),
                          firstDetail: "\(strings.t("Nominal", "标称")) \(DashboardValue.percent(calculations?.healthByNominalCapacity))",
                          secondDetail: DashboardValue.capacityPair(battery?.maxCapacity, battery?.designCapacity))
            DashboardStat(title: strings.dashboard.cycleCount, value: DashboardValue.number(battery?.cycleCount),
                          firstDetail: DashboardValue.temperature(battery?.temperatureC ?? snapshot?.state?.batteryTemperatureC, unit: unit),
                          secondDetail: "\(strings.t("Max Temp", "最高温度")) \(DashboardValue.temperature(summary?.maxTempC, unit: unit))")
            DashboardStat(title: strings.t("Charge Window", "电量区间"), value: DashboardValue.percent(charge),
                          firstDetail: "\(strings.dashboard.chargeLimit) \(DashboardValue.percent(limit))",
                          secondDetail: "\(strings.t("Min–Max", "最低–最高")) \(chargeSpread)")
            DashboardStat(title: strings.t("Power Profile", "功率概况"),
                          value: DashboardValue.reading(calculations?.systemPower, unit: "W"),
                          firstDetail: "\(strings.t("Avg System", "系统平均")) \(DashboardValue.reading(summary?.avgSystemPower, unit: "W"))",
                          secondDetail: "\(strings.t("Peak AC", "电源峰值")) \(DashboardValue.reading(summary?.maxACPower, unit: "W"))")
        }
    }
}

private struct DashboardStat: View {
    let title: String
    let value: String
    let firstDetail: String
    let secondDetail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.semibold))
            VStack(alignment: .leading, spacing: 3) {
                Text(firstDetail)
                Text(secondDetail)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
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
        let shape = RoundedRectangle(cornerRadius: 9)
        return background(.primary.opacity(0.035), in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.09), lineWidth: 0.5).allowsHitTesting(false) }
    }
}
