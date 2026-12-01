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
        case .permissionDenied: self = .permissionDenied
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
    public private(set) var actionError: String?
    public var socketPath: String { client.socketPath }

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
                        case .event(let event) where event.updatesTelemetry:
                            try await self?.refresh()
                        case .event:
                            break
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
        actionError = nil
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
        actionError = nil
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
                    if revision == self?.limitRevision { self?.actionError = error.localizedDescription }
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
        actionError = nil
        topUpTask = Task { [weak self, client] in
            do {
                _ = try await client.chargeOnceToFull()
                try await self?.refresh()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.actionError = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            self?.isToppingUp = false
            self?.topUpTask = nil
        }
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
    }
}
