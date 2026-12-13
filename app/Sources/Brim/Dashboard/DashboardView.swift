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
    let visibility: DashboardVisibility

    @State private var selectedRange = DashboardRange.live
    @State private var liveSamples = LiveSampleBuffer()
    @State private var liveSnapshot: TelemetrySnapshot?
    @State private var lastHistory: HistoryQueryResult?
    @State private var finishedRequest: DashboardRequest?
    @State private var hasLoadedActivity = false
    @State private var retryCount = 0
    @State private var waitingForStore = false
    @State private var isShareCardPresented = false
    @Environment(\.colorScheme) private var colorScheme

    private struct DashboardRequest: Equatable {
        let range: DashboardRange
        let retryCount: Int
        let isConnected: Bool
    }

    init(store: BrimStore, preferences: AppPreferences, visibility: DashboardVisibility) {
        self.visibility = visibility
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
            retryCount: retryCount,
            isConnected: store.connection == .connected
        )
        let isLoading = request.isConnected && request != finishedRequest

        GeometryReader { geometry in
            let columns = geometry.size.width < 760 ? 1 : 2
            let pairsActivity = selectedRange == .live && columns > 1
            let activity = DashboardActivityCard(
                events: request.isConnected ? store.recentEvents : [],
                isConnected: request.isConnected,
                isLoading: isLoading && !hasLoadedActivity,
                strings: strings,
                compact: pairsActivity
            )
            VStack(spacing: 0) {
                DashboardToolbar(snapshot: snapshot, strings: strings, selectedRange: $selectedRange) {
                    isShareCardPresented = true
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        DashboardHealthHero(snapshot: snapshot, strings: strings, temperatureUnit: preferences.temperatureUnit)
                        if let smart = snapshot?.state?.smart {
                            AnnualHealth(smart: smart, strings: strings, unit: preferences.temperatureUnit, socketPath: store.socketPath)
                        }
                        historyContent(isLoading: isLoading, columns: columns, pairedActivity: pairsActivity ? activity : nil)
                        if !pairsActivity {
                            activity
                        }
                        if selectedRange == .live { PeripheralSection(strings: strings) }
                        DashboardHardwareCard(
                            snapshot: snapshot,
                            lowPowerStatus: store.lowPowerStatus,
                            strings: strings,
                            showsLiveQuadrantSections: selectedRange != .live
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .background(colorScheme == .dark
                ? Color(red: 0.09, green: 0.10, blue: 0.12).opacity(0.62)
                : Color(red: 0.96, green: 0.97, blue: 0.98).opacity(0.68))
        }
        .sheet(isPresented: $isShareCardPresented) {
            HealthShareCardSheet(snapshot: snapshot, strings: strings, temperatureUnit: preferences.temperatureUnit)
        }
        .task(id: request) { await loadDashboard(request) }
        .task(id: visibility.dashboardVisible && request.isConnected && selectedRange == .live) {
            await sampleLive(active: visibility.dashboardVisible && request.isConnected && selectedRange == .live)
        }
        .onChange(of: waitingForStore && !store.isPerformingAction) { _, canLoad in
            if canLoad {
                waitingForStore = false
                retryCount += 1
            }
        }
    }

    private func loadDashboard(_ request: DashboardRequest) async {
        guard !Task.isCancelled else { return }
        waitingForStore = false
        guard request.isConnected else {
            hasLoadedActivity = false
            finishedRequest = nil
            return
        }
        guard store.connection == .connected else { return }
        guard !store.isPerformingAction else {
            waitingForStore = true
            return
        }
        if !hasLoadedActivity {
            await store.loadRecentEvents(limit: 30)
            guard !Task.isCancelled else { return }
            hasLoadedActivity = true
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
                guard visibility.dashboardVisible, !Task.isCancelled else { return }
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
    private func historyContent(isLoading: Bool, columns: Int, pairedActivity: DashboardActivityCard?) -> some View {
        let activeHistory = history ?? (isLoading ? lastHistory : nil)
        let samples = selectedRange == .live && store.connection == .connected
            ? liveSamples.chronological
            : activeHistory?.samples ?? []
        let chartLoading = selectedRange != .live && isLoading && history == nil
        let canRetry = !chartLoading && history == nil && selectedRange != .live && store.connection == .connected
        let emptyMessage: String? = if store.connection != .connected {
            strings.t("Connect to the Brim daemon to view battery readings.", "连接 Brim 守护进程以查看电池读数。")
        } else if selectedRange == .live {
            strings.t("Waiting for live readings…", "正在等待实时读数…")
        } else if canRetry {
            strings.t("Couldn’t load history for this range.", "无法加载该时间范围的历史记录。")
        } else {
            nil
        }
        let battery = snapshot?.power?.battery
        DashboardCharts(
            samples: samples,
            from: selectedRange == .live ? nil : activeHistory?.from,
            to: selectedRange == .live ? nil : activeHistory?.to,
            range: selectedRange,
            columns: columns,
            isLoading: chartLoading,
            emptyMessage: emptyMessage,
            onRetry: canRetry ? { retryCount += 1 } : nil,
            currentLimit: snapshot?.state?.upperLimit,
            liveBattery: battery,
            livePower: snapshot?.power,
            pairedActivity: pairedActivity,
            config: snapshot?.state?.config,
            temperatureUnit: preferences.temperatureUnit,
            strings: strings
        )
    }
}

struct DashboardToolbar: View {
    let snapshot: TelemetrySnapshot?
    let strings: BrimL10n
    @Binding var selectedRange: DashboardRange
    let onGenerateShareCard: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DashboardToolbarLayout {
            title
                .allowsHitTesting(false)
            rangePicker
            reportButton
        }
        .background {
            WindowTitleDragArea()
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.025))
        .overlay(alignment: .bottom) {
            BrimHairline().allowsHitTesting(false)
        }
    }

    private var status: (text: String, color: Color)? {
        guard let state = snapshot?.state else { return nil }
        let battery = snapshot?.power?.battery
        let hasCalibration = snapshot?.activeCalibration != nil
        let mode = state.displayStatusMode(battery: battery, hasCalibration: hasCalibration)
        let title = state.presentation(battery: battery, hasCalibration: hasCalibration, strings: strings).title
        let text = (state.currentCharge ?? battery?.systemChargePercent).map { "\($0)% · \(title)" } ?? title
        let color = mode == .holding ? BrimPalette.charging(for: colorScheme)
            : BrimPalette.semantic(mode, scheme: colorScheme)
        return (text, color)
    }

    var title: some View {
        HStack(spacing: 7) {
            BrimGlyphMark(size: 14)
            Text(strings.t("Battery Analytics", "电池分析"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .layoutPriority(1)
            if let status {
                Circle()
                    .fill(status.color)
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(status.text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .brimNumericTransition(status.text, reduceMotion: reduceMotion)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .accessibilityElement(children: .combine)
    }

    var rangePicker: some View {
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

    var reportButton: some View {
        Button(action: onGenerateShareCard) {
            Label(strings.t("Report Card", "体检分享卡"), systemImage: "square.and.arrow.up")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .controlSize(.small)
        .brimAdaptiveGlassButton(active: false)
        .disabled(snapshot?.power == nil)
        .help(strings.t("Generate a battery health card to share or keep", "生成一张可保存或分享的电池体检图卡"))
    }
}

struct DashboardToolbarLayout: Layout {
    private let height: CGFloat = 52
    private let spacing: CGFloat = 12
    private let trailingInset: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let pickerWidth = subviews[1].sizeThatFits(.unspecified).width
        let leadingWidth = BrimGlass.trafficLightInset + subviews[0].sizeThatFits(.unspecified).width
        let trailingWidth = trailingInset + subviews[2].sizeThatFits(.unspecified).width
        let idealWidth = pickerWidth + 2 * (max(leadingWidth, trailingWidth) + spacing)
        return CGSize(width: proposal.width ?? idealWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let pickerWidth = subviews[1].sizeThatFits(.unspecified).width
        // Reserve equal space on both sides of the picker so toolbar content can't shift its center.
        let sideWidth = (bounds.width - pickerWidth) / 2 - spacing
        let leadingX = bounds.minX + BrimGlass.trafficLightInset
        let trailingX = bounds.maxX - trailingInset
        subviews[0].place(at: CGPoint(x: leadingX, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: max(0, sideWidth - BrimGlass.trafficLightInset), height: height))
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: trailingX, y: bounds.midY), anchor: .trailing,
                          proposal: ProposedViewSize(width: max(0, sideWidth - trailingInset), height: height))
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

enum DashboardValue {
    static let unavailable = "—"

    static func number(_ value: Int?) -> String { value?.formatted() ?? unavailable }
    static func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? unavailable }
    static func capacity(_ value: Int?) -> String { value.map { "\($0.formatted()) mAh" } ?? unavailable }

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
