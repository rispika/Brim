import Foundation
import Observation

public enum DaemonConnectionState: Equatable, Sendable {
    case connecting
    case connected
    case daemonNotRunning
    case permissionDenied
    case error(String)

    init(error: any Error) {
        switch error as? DaemonConnectionError {
        case .daemonNotRunning: self = .daemonNotRunning
        case .permissionDenied, .httpError(403, _): self = .permissionDenied
        default: self = .error(error.localizedDescription)
        }
    }
}

@MainActor
@Observable
public final class BrimStore {
    public private(set) var connection: DaemonConnectionState = .connecting
    public private(set) var snapshot: TelemetrySnapshot?
    public private(set) var pendingLimit: Int?
    public private(set) var isToppingUp = false
    public private(set) var actionFailure: (any Error)?
    public var actionError: String? { actionFailure?.localizedDescription }
    public private(set) var actionMessage: String?
    public private(set) var history: HistoryQueryResult?
    public private(set) var recentEvents: [ActivityEvent] = []
    public private(set) var schedules: [ScheduleRule] = []
    public private(set) var lowPowerStatus: LowPowerStatus?
    public private(set) var isPerformingAction = false
    public var socketPath: String { client.socketPath }
    @ObservationIgnored public var onDaemonEvent: (@MainActor (DaemonEvent) -> Void)?

    private let client: DaemonClient
    private let initialBackoff: Duration
    private let maximumBackoff: Duration
    private let refreshInterval: Duration
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var fallbackTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var topUpTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshSequence = 0
    @ObservationIgnored private var lastAppliedRefresh = 0
    @ObservationIgnored private var popoverOpen = false
    @ObservationIgnored private var limitRevision = 0
    @ObservationIgnored private var limitDeadline = ContinuousClock.now

    public convenience init(client: DaemonClient = DaemonClient()) {
        self.init(client: client, initialBackoff: .seconds(1), maximumBackoff: .seconds(10),
                  refreshInterval: .seconds(10))
    }

    init(client: DaemonClient, initialBackoff: Duration, maximumBackoff: Duration, refreshInterval: Duration) {
        self.client = client
        self.initialBackoff = initialBackoff
        self.maximumBackoff = maximumBackoff
        self.refreshInterval = refreshInterval
    }

    deinit {
        connectionTask?.cancel()
        fallbackTask?.cancel()
        limitTask?.cancel()
        topUpTask?.cancel()
    }

    public func start() {
        guard connectionTask == nil else { return }
        connection = .connecting
        connectionTask = Task { [weak self, client, initialBackoff, maximumBackoff] in
            var backoff = initialBackoff
            while !Task.isCancelled {
                let subscription = client.eventUpdates()
                var retry = Duration.zero
                do {
                    defer { subscription.cancel() }
                    for try await update in subscription.events {
                        try Task.checkCancellation()
                        switch update {
                        case .opened:
                            try await self?.refresh()
                            try Task.checkCancellation()
                            self?.connection = .connected
                            backoff = initialBackoff
                        case .retry(let interval):
                            retry = min(interval, maximumBackoff)
                        case .event(let event):
                            self?.onDaemonEvent?(event)
                            try Task.checkCancellation()
                            if event.updatesTelemetry { try await self?.refresh() }
                        }
                    }
                    try Task.checkCancellation()
                    throw transportError("The daemon closed its event stream.")
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.invalidateSnapshot()
                    self?.connection = DaemonConnectionState(error: error)
                }
                do {
                    try await Task.sleep(for: max(backoff, retry))
                } catch {
                    return
                }
                backoff = min(backoff * 2, maximumBackoff)
            }
        }
        startFallback()
    }

    public func stop() {
        generation += 1
        connectionTask?.cancel()
        fallbackTask?.cancel()
        limitTask?.cancel()
        topUpTask?.cancel()
        connectionTask = nil
        fallbackTask = nil
        limitTask = nil
        topUpTask = nil
        pendingLimit = nil
        isToppingUp = false
        actionFailure = nil
        actionMessage = nil
        history = nil
        schedules = []
        lowPowerStatus = nil
        isPerformingAction = false
        invalidateSnapshot()
        connection = .connecting
    }

    public func retry() {
        stop()
        start()
    }

    public func setPopoverOpen(_ open: Bool) {
        guard popoverOpen != open else { return }
        popoverOpen = open
        if open {
            startFallback()
        } else {
            fallbackTask?.cancel()
            fallbackTask = nil
        }
    }

    public var availableLimits: [Int] {
        guard let state = snapshot?.state, state.capabilities.chargingControl else { return [] }
        let supported = state.capabilities.supportedLimits ?? []
        if !supported.isEmpty {
            return Set(supported.filter { (10...100).contains($0) }).sorted()
        }
        let delta = state.config?.lowerLimitDelta
            ?? (min(max(state.upperLimit, 0), 100) - min(max(state.lowerLimit, 0), 100))
        let minimum = state.chargeControlMode == .native ? 10 : max(10, min(delta, 100) + 11)
        return minimum <= 100 ? Array(minimum...100) : []
    }

    public func scheduleLimit(_ limit: Int) {
        guard connection == .connected, !isToppingUp, availableLimits.contains(limit) else { return }
        guard limit != pendingLimit, pendingLimit != nil || limit != snapshot?.state?.upperLimit else { return }
        pendingLimit = limit
        actionFailure = nil
        limitRevision += 1
        limitDeadline = .now + .milliseconds(350)
        guard limitTask == nil else { return }

        limitTask = Task { [weak self, client] in
            while let deadline = self?.limitDeadline, let revision = self?.limitRevision {
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                    try Task.checkCancellation()
                    guard revision == self?.limitRevision else { continue }
                    guard let limit = self?.pendingLimit, self?.connection == .connected,
                          self?.availableLimits.contains(limit) == true else { break }
                    _ = try await client.setLimit(limit)
                    try await self?.refresh()
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    if revision == self?.limitRevision { self?.actionFailure = error }
                }
                guard !Task.isCancelled else { return }
                if revision == self?.limitRevision { break }
            }
            self?.pendingLimit = nil
            self?.limitTask = nil
        }
    }

    public var canQuickTopUp: Bool {
        connection == .connected && pendingLimit == nil && !isToppingUp
            && snapshot?.state?.capabilities.chargingControl == true
    }

    public func quickTopUp() {
        guard canQuickTopUp else { return }
        isToppingUp = true
        actionFailure = nil
        topUpTask = Task { [weak self, client] in
            do {
                _ = try await client.chargeOnceToFull()
                try await self?.refresh()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.actionFailure = error
            }
            guard !Task.isCancelled else { return }
            self?.isToppingUp = false
            self?.topUpTask = nil
        }
    }

    // MARK: - Phase 2 actions

    @discardableResult
    public func chargeOnce(target: Int) async -> String? {
        await perform { try await $0.chargeOnce(target: target) }
    }

    public func chargeOnceToLimit() {
        guard canQuickTopUp else { return }
        isToppingUp = true
        actionFailure = nil
        topUpTask = Task { [weak self, client] in
            do {
                _ = try await client.chargeOnceToLimit()
                try await self?.refresh()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.actionFailure = error
            }
            guard !Task.isCancelled else { return }
            self?.isToppingUp = false
            self?.topUpTask = nil
        }
    }

    @discardableResult
    public func disable(for duration: String) async -> String? {
        await perform { try await $0.disableFor(duration: duration) }
    }

    @discardableResult
    public func disableAdapter(for duration: String) async -> String? {
        await perform { try await $0.disableAdapterFor(duration: duration) }
    }

    @discardableResult
    public func setLowerLimitDelta(_ delta: Int) async -> String? {
        await perform { try await $0.setLowerLimitDelta(delta) }
    }

    @discardableResult
    public func setHeatProtection(enabled: Bool, thresholdC: Double? = nil,
                                  hysteresisC: Double? = nil) async -> String? {
        await perform {
            try await $0.setHeatProtection(enabled: enabled, thresholdC: thresholdC, hysteresisC: hysteresisC)
        }
    }

    @discardableResult
    public func setAutoDischarge(enabled: Bool, minBattery: Int? = nil) async -> String? {
        await perform { try await $0.setAutoDischarge(enabled: enabled, minBattery: minBattery) }
    }

    @discardableResult
    public func setMagSafeLED(mode: String) async -> String? {
        await perform { try await $0.setMagSafeLED(mode: mode) }
    }

    @discardableResult
    public func setMagSafeLEDSleepOff(_ enabled: Bool) async -> String? {
        await perform { try await $0.setMagSafeLEDSleepOff(enabled) }
    }

    @discardableResult
    public func setPreventIdleSleep(_ enabled: Bool) async -> String? {
        await perform { try await $0.setPreventIdleSleep(enabled) }
    }

    @discardableResult
    public func setDisableChargingPreSleep(_ enabled: Bool) async -> String? {
        await perform { try await $0.setDisableChargingPreSleep(enabled) }
    }

    @discardableResult
    public func setPreventSystemSleep(_ enabled: Bool) async -> String? {
        await perform { try await $0.setPreventSystemSleep(enabled) }
    }

    @discardableResult
    public func setAllowDisplaySleep(_ enabled: Bool) async -> String? {
        await perform { try await $0.setAllowDisplaySleep(enabled) }
    }

    @discardableResult
    public func setPreventSleepOnAdapterDisable(_ enabled: Bool) async -> String? {
        await perform { try await $0.setPreventSleepOnAdapterDisable(enabled) }
    }

    @discardableResult
    public func setAdapterMode(_ enabled: Bool) async -> String? {
        await perform { try await $0.setAdapterMode(enabled) }
    }

    @discardableResult
    public func setNoDrain(_ enabled: Bool) async -> String? {
        await perform { try await $0.setNoDrain(enabled) }
    }

    public func refreshLowPowerMode() async {
        lowPowerStatus = await performLookingUp { try await $0.fetchLowPowerMode() }
    }

    @discardableResult
    public func setLowPowerMode(scope: String = "all", enabled: Bool) async -> String? {
        await perform { try await $0.setLowPowerMode(scope: scope, enabled: enabled) }
    }

    @discardableResult
    public func setPowerMode(scope: String = "all", mode: PowerMode) async -> String? {
        await perform { try await $0.setPowerMode(scope: scope, mode: mode) }
    }

    @discardableResult
    public func setLowPowerModeAuto(onDischarge: Bool? = nil, onBattery: Bool? = nil, belowPercent: Int? = nil) async -> String? {
        await perform { try await $0.setLowPowerModeAuto(onDischarge: onDischarge, onBattery: onBattery, belowPercent: belowPercent) }
    }

    @discardableResult
    public func changeCalibrationSchedule(_ action: DaemonClient.CalibrationSchedule) async -> String? {
        await perform { try await $0.changeCalibrationSchedule(action) }
    }

    @discardableResult
    public func startCalibration() async -> String? {
        await perform { try await $0.startCalibration() }
    }

    @discardableResult
    public func pauseCalibration() async -> String? {
        await perform { try await $0.pauseCalibration() }
    }

    @discardableResult
    public func resumeCalibration() async -> String? {
        await perform { try await $0.resumeCalibration() }
    }

    @discardableResult
    public func cancelCalibration() async -> String? {
        await perform { try await $0.cancelCalibration() }
    }

    @discardableResult
    public func setCalibrationDischargeThreshold(_ threshold: Int) async -> String? {
        await perform { try await $0.setCalibrationDischargeThreshold(threshold) }
    }

    @discardableResult
    public func setCalibrationHoldDuration(_ minutes: Int) async -> String? {
        await perform { try await $0.setCalibrationHoldDuration(minutes) }
    }

    public func loadHistory(range: HistoryRange = .twentyFourHours, maxPoints: Int = 360) async {
        history = await performLookingUp { try await $0.fetchHistory(range: range, maxPoints: maxPoints) }
    }

    public func loadRecentEvents(limit: Int = 50) async {
        if let events = await performLookingUp({ try await $0.fetchRecentEvents(limit: limit) }) {
            recentEvents = events
        }
    }

    public func loadSchedules() async {
        if let rules = await performLookingUp({ try await $0.fetchSchedules() }) {
            schedules = rules
        }
    }

    @discardableResult
    public func upsertSchedule(_ rule: ScheduleRule) async -> ScheduleRule? {
        let saved = await performLookingUp { try await $0.upsertSchedule(rule) }
        if saved != nil { await loadSchedules() }
        return saved
    }

    @discardableResult
    public func deleteSchedule(id: String) async -> String? {
        let message = await perform { try await $0.deleteSchedule(id: id) }
        if message != nil { await loadSchedules() }
        return message
    }

    @discardableResult
    public func setScheduleEnabled(id: String, enabled: Bool) async -> ScheduleRule? {
        let updated = await performLookingUp { try await $0.setScheduleEnabled(id: id, enabled: enabled) }
        if let updated {
            schedules = schedules.map { $0.id == updated.id ? updated : $0 }
        }
        return updated
    }

    @discardableResult
    private func perform(_ operation: @Sendable (DaemonClient) async throws -> String) async -> String? {
        guard connection == .connected, !isPerformingAction else { return nil }
        isPerformingAction = true
        actionFailure = nil
        actionMessage = nil
        defer { isPerformingAction = false }
        do {
            let message = try await operation(client)
            actionMessage = message
            try await refresh()
            return message
        } catch is CancellationError {
            return nil
        } catch {
            actionFailure = error
            return nil
        }
    }

    private func performLookingUp<Value>(_ operation: @Sendable (DaemonClient) async throws -> Value) async -> Value? {
        guard connection == .connected, !isPerformingAction else { return nil }
        isPerformingAction = true
        actionFailure = nil
        defer { isPerformingAction = false }
        do {
            return try await operation(client)
        } catch is CancellationError {
            return nil
        } catch {
            actionFailure = error
            return nil
        }
    }

    public func scheduleDeparture(_ date: Date) async -> Bool {
        await perform { try await $0.smart(.init("departure", date: date, target: 100)) } != nil
    }

    public func smart(_ request: SmartRequest) async {
        await perform { try await $0.smart(request) }
    }

    private func startFallback() {
        guard popoverOpen, connectionTask != nil else { return }
        fallbackTask = Task { [weak self, refreshInterval] in
            while !Task.isCancelled {
                if self?.connection == .connected { try? await self?.refresh() }
                do {
                    try await Task.sleep(for: refreshInterval)
                } catch {
                    return
                }
            }
        }
    }

    private func invalidateSnapshot() {
        refreshSequence += 1
        lastAppliedRefresh = refreshSequence
        snapshot = nil
    }
    private func refresh() async throws {
        let currentGeneration = generation
        refreshSequence += 1
        let sequence = refreshSequence
        let telemetry = try await client.fetchTelemetry()
        try Task.checkCancellation()
        guard currentGeneration == generation, sequence > lastAppliedRefresh else { return }
        lastAppliedRefresh = sequence
        snapshot = telemetry
        if let state = telemetry.state { WidgetSnapshot.publish(state) }
        if let mode = telemetry.state?.lowPowerMode {
            lowPowerStatus = mode
        }
    }
}
