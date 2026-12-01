import AppKit
import Darwin
import Foundation

/// A single app consuming battery energy over a sampling window.
public struct EnergyConsumer: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    public let bundleIdentifier: String?
    public let name: String
    /// Approximate CPU-equivalent utilization percentage over the sampling window (e.g. 0..800 for multi-core).
    public let cpuPercent: Double
    /// Composite energy impact score combining CPU time delta + idle wakeups delta (higher = heavier battery drain).
    public let energyScore: Double
    /// Idle wakeups per second over the sampling window.
    public let wakeupsPerSecond: Double

    public var id: pid_t { pid }

    public init(pid: pid_t, bundleIdentifier: String?, name: String, cpuPercent: Double,
                energyScore: Double, wakeupsPerSecond: Double) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.cpuPercent = cpuPercent
        self.energyScore = energyScore
        self.wakeupsPerSecond = wakeupsPerSecond
    }
}

/// A raw, cumulative counter reading for one process at one instant.
///
/// Snapshots are absolute counters, not deltas. `EnergySampler` diffs consecutive readings
/// to derive rates, which is why the first sample only establishes a baseline.
public struct ProcessUsageSnapshot: Equatable, Sendable {
    public let pid: pid_t
    public let bundleIdentifier: String?
    public let name: String
    /// Cumulative user + system CPU time in nanoseconds.
    public let cpuTimeNanoseconds: UInt64
    /// Cumulative idle wakeups (package + interrupt) attributed to the process.
    public let idleWakeups: UInt64

    public init(pid: pid_t, bundleIdentifier: String?, name: String,
                cpuTimeNanoseconds: UInt64, idleWakeups: UInt64) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.cpuTimeNanoseconds = cpuTimeNanoseconds
        self.idleWakeups = idleWakeups
    }
}

/// Source of cumulative per-process usage counters.
public protocol ProcessEnergyProvider: Sendable {
    /// Current cumulative counters for every process worth monitoring.
    ///
    /// Implementations should skip processes they cannot inspect instead of failing.
    func snapshots() -> [ProcessUsageSnapshot]
}

/// Mach absolute time conversion factors.
///
/// On Apple Silicon (`numer == 125`, `denom == 3`) Mach ticks are not nanoseconds, so raw
/// `ri_user_time` / `ri_system_time` values must be scaled before use.
struct MachTimebase: Equatable, Sendable {
    let numer: UInt32
    let denom: UInt32

    static let system = MachTimebase(queryingSystem: ())

    init(numer: UInt32, denom: UInt32) {
        self.numer = numer
        self.denom = denom
    }

    private init(queryingSystem: Void) {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom != 0 else {
            self.init(numer: 1, denom: 1)
            return
        }
        self.init(numer: info.numer, denom: info.denom)
    }

    /// Converts Mach absolute time ticks to nanoseconds without overflowing.
    func nanoseconds(fromTicks ticks: UInt64) -> UInt64 {
        guard denom != 0 else { return ticks }
        let divisor = UInt64(denom)
        let multiplier = UInt64(numer)
        let (whole, remainder) = ticks.quotientAndRemainder(dividingBy: divisor)
        let (scaledWhole, wholeOverflow) = whole.multipliedReportingOverflow(by: multiplier)
        let (scaledRemainder, remainderOverflow) = remainder.multipliedReportingOverflow(by: multiplier)
        guard !wholeOverflow, !remainderOverflow else {
            let fallback = Double(ticks) * Double(multiplier) / Double(divisor)
            return fallback >= Double(UInt64.max) ? UInt64.max : UInt64(fallback.rounded())
        }
        let (total, totalOverflow) = scaledWhole.addingReportingOverflow(scaledRemainder / divisor)
        return totalOverflow ? UInt64.max : total
    }
}

/// Reads live counters from the running GUI apps the user actually sees.
///
/// Process discovery uses `NSWorkspace` (regular activation policy only, Brim excluded) so the
/// list matches "Apps Using Significant Energy". Counters come from `proc_pid_rusage`, which is a
/// cheap, unprivileged `libproc` call; processes that disappear or deny access are skipped.
public struct LiveProcessEnergyProvider: ProcessEnergyProvider {
    private let timebase: MachTimebase
    private let ignoredPID: pid_t

    public init() {
        self.init(timebase: .system, ignoredPID: ProcessInfo.processInfo.processIdentifier)
    }

    init(timebase: MachTimebase, ignoredPID: pid_t) {
        self.timebase = timebase
        self.ignoredPID = ignoredPID
    }

    public func snapshots() -> [ProcessUsageSnapshot] {
        NSWorkspace.shared.runningApplications
            .compactMap { application in
                let pid = application.processIdentifier
                guard application.activationPolicy == .regular,
                      pid > 0,
                      pid != ignoredPID,
                      let usage = Self.usage(for: pid, timebase: timebase) else { return nil }
                return ProcessUsageSnapshot(
                    pid: pid,
                    bundleIdentifier: application.bundleIdentifier,
                    name: application.localizedName ?? application.bundleIdentifier ?? "pid \(pid)",
                    cpuTimeNanoseconds: usage.cpuTimeNanoseconds,
                    idleWakeups: usage.idleWakeups
                )
            }
            .sorted { $0.pid < $1.pid }
    }

    private static func usage(for pid: pid_t,
                              timebase: MachTimebase) -> (cpuTimeNanoseconds: UInt64, idleWakeups: UInt64)? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard status == 0 else { return nil }

        let cpuTime = info.ri_user_time.addingReportingOverflow(info.ri_system_time)
        guard !cpuTime.overflow else { return nil }
        let wakeups = info.ri_pkg_idle_wkups.addingReportingOverflow(info.ri_interrupt_wkups)
        return (
            timebase.nanoseconds(fromTicks: cpuTime.partialValue),
            wakeups.overflow ? UInt64.max : wakeups.partialValue
        )
    }
}

/// Stateful sampler that turns cumulative counters into per-app energy rankings.
///
/// The first sample only records a baseline, so a fresh popover never shows a spike fabricated
/// from hours of accumulated counters. Subsequent samples diff against that baseline.
public actor EnergySampler {
    private struct Reading: Sendable {
        let cpuTimeNanoseconds: UInt64
        let idleWakeups: UInt64
    }

    private let provider: any ProcessEnergyProvider
    private let clock: @Sendable () -> Date
    private var previousReadings: [pid_t: Reading] = [:]
    private var previousSampleTime: Date?

    public init(provider: any ProcessEnergyProvider = LiveProcessEnergyProvider(),
                clock: @escaping @Sendable () -> Date = Date.init) {
        self.provider = provider
        self.clock = clock
    }

    /// Samples the provider and returns the heaviest consumers over the elapsed window.
    ///
    /// - Parameters:
    ///   - limit: Maximum number of consumers returned.
    ///   - minimumScore: Consumers scoring below this are dropped.
    /// - Returns: Consumers sorted by descending `energyScore`, empty on the first sample.
    public func sample(limit: Int = 5, minimumScore: Double = 1.0) async -> [EnergyConsumer] {
        let now = clock()
        let snapshots = provider.snapshots()
        let currentReadings = Dictionary(
            snapshots.map { ($0.pid, Reading(cpuTimeNanoseconds: $0.cpuTimeNanoseconds, idleWakeups: $0.idleWakeups)) },
            uniquingKeysWith: { _, latest in latest }
        )
        let previous = previousReadings
        let previousTime = previousSampleTime

        // Always refresh the baseline so exited PIDs are pruned and counters stay current.
        previousReadings = currentReadings
        previousSampleTime = now

        // First sample (or an empty baseline) only establishes the reference point.
        guard let previousTime, !previous.isEmpty else { return [] }
        guard limit > 0 else { return [] }

        let elapsedSeconds = max(now.timeIntervalSince(previousTime), 0.1)
        guard elapsedSeconds.isFinite else { return [] }

        var consumers: [EnergyConsumer] = []
        consumers.reserveCapacity(snapshots.count)

        for snapshot in snapshots {
            guard let reading = previous[snapshot.pid] else { continue }
            // Negative deltas mean counter wrap or PID reuse by an unrelated process.
            guard snapshot.cpuTimeNanoseconds >= reading.cpuTimeNanoseconds,
                  snapshot.idleWakeups >= reading.idleWakeups else { continue }

            let cpuSeconds = Double(snapshot.cpuTimeNanoseconds - reading.cpuTimeNanoseconds) / 1_000_000_000.0
            let cpuPercent = cpuSeconds / elapsedSeconds * 100.0
            let wakeupsPerSecond = Double(snapshot.idleWakeups - reading.idleWakeups) / elapsedSeconds
            let energyScore = cpuPercent + wakeupsPerSecond * 0.25
            guard energyScore >= minimumScore else { continue }

            consumers.append(
                EnergyConsumer(
                    pid: snapshot.pid,
                    bundleIdentifier: snapshot.bundleIdentifier,
                    name: snapshot.name,
                    cpuPercent: cpuPercent,
                    energyScore: energyScore,
                    wakeupsPerSecond: wakeupsPerSecond
                )
            )
        }

        consumers.sort { lhs, rhs in
            if lhs.energyScore != rhs.energyScore { return lhs.energyScore > rhs.energyScore }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.pid < rhs.pid
        }
        return Array(consumers.prefix(limit))
    }

    /// Drops the baseline so the next sample starts fresh instead of reporting stale deltas.
    public func reset() {
        previousReadings = [:]
        previousSampleTime = nil
    }
}
