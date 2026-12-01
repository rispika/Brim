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
        let request = HistoryRequest(
            range: selectedRange,
            refreshCount: refreshCount,
            isConnected: store.connection == .connected
        )
        let isLoading = request.isConnected && request != finishedRequest

        GeometryReader { geometry in
            VStack(spacing: 0) {
                BrimWindowHeader(
                    title: strings.t("Battery Analytics", "电池分析"),
                    subtitle: headerSubtitle
                ) {
                    rangePicker
                } trailing: {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .accessibilityLabel(strings.dashboard.loading)
                    }
                    BrimChromeIconButton(
                        symbol: "arrow.clockwise",
                        help: strings.t("Refresh", "刷新"),
                        size: 28
                    ) {
                        if request.isConnected && !isLoading { refreshCount += 1 }
                    }
                    .disabled(!request.isConnected || isLoading)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        summaryStrip(compact: geometry.size.width < 680)
                        historyContent(isLoading: isLoading, columns: geometry.size.width < 760 ? 1 : 2)
                        DashboardHardwareCard(
                            snapshot: store.snapshot,
                            lowPowerStatus: store.lowPowerStatus,
                            strings: strings
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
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

    private var headerSubtitle: String? {
        guard let state = store.snapshot?.state else { return nil }
        let mode = state.presentation(
            battery: store.snapshot?.power?.battery,
            hasCalibration: store.snapshot?.activeCalibration != nil,
            strings: strings
        ).title
        if let charge = state.currentCharge {
            return "\(charge)% · \(mode)"
        }
        return mode
    }

    private var rangePicker: some View {
        HStack(spacing: 2) {
            ForEach(HistoryRange.allCases, id: \.self) { range in
                let selected = range == selectedRange
                Button {
                    selectedRange = range
                } label: {
                    Text(range.rawValue)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color.primary.opacity(0.13))
                                    .overlay {
                                        Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                                    }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(3)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.dashboard.history)
    }

    private func loadHistory(_ request: HistoryRequest) async {
        guard !Task.isCancelled else { return }
        waitingForStore = false
        guard request.isConnected, store.connection == .connected else { return }
        finishedRequest = nil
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
            DashboardCharts(
                history: history,
                range: selectedRange,
                columns: columns,
                currentLimit: store.snapshot?.state?.upperLimit,
                config: store.snapshot?.state?.config,
                temperatureUnit: preferences.temperatureUnit,
                strings: strings
            )
            .id(selectedRange)
        } else if isLoading {
            historyStatus(strings.dashboard.loading, icon: "clock", detail: nil)
        } else if store.connection != .connected {
            historyStatus(
                strings.dashboard.history,
                icon: "chart.xyaxis.line",
                detail: strings.t("Connect to the Brim daemon to load battery history.", "连接 Brim 守护进程以加载电池历史。")
            )
        } else if history == nil {
            historyStatus(strings.t("Couldn’t Load History", "无法加载历史记录"), icon: "exclamationmark.circle", detail: nil)
        } else {
            historyStatus(
                strings.dashboard.noData,
                icon: "chart.xyaxis.line",
                detail: strings.t("No battery readings were recorded in this range yet.", "此时间范围内暂无历史记录，后台每分钟会自动采集。")
            )
        }
    }

    private func historyStatus(_ title: String, icon: String, detail: String?) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 168)
        .brimGlassCard()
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
                secondDetail: "\(strings.t("Peak", "最高")) \(DashboardValue.temperature(summary?.maxTempC, unit: unit))"
            )
            DashboardStat(
                title: strings.t("Charge Level", "当前电量"),
                symbol: "battery.75percent",
                tint: Color(red: 0.22, green: 0.78, blue: 0.82),
                value: DashboardValue.percent(charge),
                firstDetail: "\(strings.dashboard.chargeLimit) \(DashboardValue.percent(limit))",
                secondDetail: "\(strings.t("Range", "区间")) \(chargeSpread)"
            )
            DashboardStat(
                title: strings.t("System Power", "系统功耗"),
                symbol: "bolt.fill",
                tint: .orange,
                value: DashboardValue.reading(calculations?.systemPower, unit: "W"),
                firstDetail: "\(strings.t("Avg", "平均")) \(DashboardValue.reading(summary?.avgSystemPower, unit: "W"))",
                secondDetail: "\(strings.t("Peak AC", "电源峰值")) \(DashboardValue.reading(summary?.maxACPower, unit: "W"))"
            )
        }
    }
}

private struct DashboardStat: View {
    let title: String
    let symbol: String
    let tint: Color
    let value: String
    let firstDetail: String
    let secondDetail: String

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
            VStack(alignment: .leading, spacing: 2) {
                Text(firstDetail)
                Text(secondDetail)
            }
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
