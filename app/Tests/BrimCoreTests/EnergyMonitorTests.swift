@testable import BrimCore
import Foundation
import os
import Testing

struct EnergyMonitorTests {
    @Test
    func firstSampleOnlyEstablishesBaseline() async {
        let provider = MockEnergyProvider([
            snapshot(pid: 100, name: "Chrome", cpu: 5_000_000_000, wakeups: 500),
        ])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        #expect(await sampler.sample() == [])

        // Nothing consumed since the baseline: no fabricated activity on the very first read.
        #expect(await sampler.sample() == [])
    }

    @Test
    func computesRatesOverElapsedWindow() async throws {
        let provider = MockEnergyProvider([
            snapshot(pid: 100, bundleIdentifier: "com.google.Chrome", name: "Chrome", cpu: 0, wakeups: 0),
        ])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()

        // 2 CPUs-seconds of CPU time and 40 wakeups across a 2 second window.
        provider.set([
            snapshot(pid: 100, bundleIdentifier: "com.google.Chrome", name: "Chrome",
                     cpu: 2_000_000_000, wakeups: 40),
        ])
        clock.advance(by: 2)

        let consumers = await sampler.sample(minimumScore: 0)
        let consumer = try #require(consumers.first)
        #expect(consumers.count == 1)
        #expect(consumer.pid == 100)
        #expect(consumer.bundleIdentifier == "com.google.Chrome")
        #expect(consumer.name == "Chrome")
        #expect(abs(consumer.cpuPercent - 100) < 0.000_1)
        #expect(abs(consumer.wakeupsPerSecond - 20) < 0.000_1)
        #expect(abs(consumer.energyScore - 105) < 0.000_1)
        #expect(consumer.id == 100)
    }

    @Test
    func clampsTinyElapsedWindows() async throws {
        let provider = MockEnergyProvider([snapshot(pid: 100, cpu: 0, wakeups: 0)])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()

        // 1 CPU-second in a 0.01s window would read as 10_000%, but the window floors at 0.1s.
        provider.set([snapshot(pid: 100, cpu: 1_000_000_000, wakeups: 0)])
        clock.advance(by: 0.01)

        let consumer = try #require(await sampler.sample(minimumScore: 0).first)
        #expect(abs(consumer.cpuPercent - 1_000) < 0.000_1)
    }

    @Test
    func sortsHeaviestConsumersFirstAndAppliesLimits() async {
        let provider = MockEnergyProvider([
            snapshot(pid: 1, name: "Light", cpu: 0, wakeups: 0),
            snapshot(pid: 2, name: "Medium", cpu: 0, wakeups: 0),
            snapshot(pid: 3, name: "Heavy", cpu: 0, wakeups: 0),
        ])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()

        provider.set([
            snapshot(pid: 1, name: "Light", cpu: 10_000_000, wakeups: 0),
            snapshot(pid: 2, name: "Medium", cpu: 500_000_000, wakeups: 400),
            snapshot(pid: 3, name: "Heavy", cpu: 900_000_000, wakeups: 800),
        ])
        clock.advance(by: 1)

        let all = await sampler.sample(minimumScore: 0)
        #expect(all.map(\.name) == ["Heavy", "Medium", "Light"])

        // Keep the apps busy for the next window so the sampler has fresh deltas to rank.
        provider.set([
            snapshot(pid: 1, name: "Light", cpu: 20_000_000, wakeups: 0),
            snapshot(pid: 2, name: "Medium", cpu: 1_000_000_000, wakeups: 800),
            snapshot(pid: 3, name: "Heavy", cpu: 1_900_000_000, wakeups: 1_600),
        ])
        clock.advance(by: 1)

        let limited = await sampler.sample(limit: 2, minimumScore: 0)
        #expect(limited.map(\.name) == ["Heavy", "Medium"])

        // minimumScore filters anything below the threshold instead of padding the list.
        provider.set([
            snapshot(pid: 1, name: "Light", cpu: 30_000_000, wakeups: 0),
            snapshot(pid: 2, name: "Medium", cpu: 1_500_000_000, wakeups: 1_200),
            snapshot(pid: 3, name: "Heavy", cpu: 2_800_000_000, wakeups: 2_400),
        ])
        clock.advance(by: 1)

        let filtered = await sampler.sample(limit: 5, minimumScore: 70)
        #expect(filtered.map(\.name) == ["Heavy", "Medium"])

        #expect(await sampler.sample(limit: 0, minimumScore: 0) == [])
    }

    @Test
    func breaksScoreTiesByNameThenPID() async {
        let provider = MockEnergyProvider([
            snapshot(pid: 20, name: "Bravo", cpu: 0, wakeups: 0),
            snapshot(pid: 10, name: "Bravo", cpu: 0, wakeups: 0),
            snapshot(pid: 30, name: "Alpha", cpu: 0, wakeups: 0),
        ])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()

        provider.set([
            snapshot(pid: 20, name: "Bravo", cpu: 1_000_000_000, wakeups: 0),
            snapshot(pid: 10, name: "Bravo", cpu: 1_000_000_000, wakeups: 0),
            snapshot(pid: 30, name: "Alpha", cpu: 1_000_000_000, wakeups: 0),
        ])
        clock.advance(by: 1)

        let consumers = await sampler.sample(minimumScore: 0)
        #expect(consumers.map(\.pid) == [30, 10, 20])
    }

    @Test
    func prunesExitedProcessesAndIgnoresReappearingOnes() async {
        let provider = MockEnergyProvider([
            snapshot(pid: 100, name: "Chrome", cpu: 0, wakeups: 0),
            snapshot(pid: 200, name: "Slack", cpu: 0, wakeups: 0),
        ])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()

        // Idle apps produce zero deltas, so nothing clears the minimum score.
        provider.set([snapshot(pid: 100, name: "Chrome", cpu: 0, wakeups: 0)])
        clock.advance(by: 1)
        #expect(await sampler.sample(minimumScore: 1) == [])

        // Slack's PID is reused much later. Because the baseline was pruned when it quit, the huge
        // counter values cannot be misread as an enormous spike.
        provider.set([
            snapshot(pid: 100, name: "Chrome", cpu: 0, wakeups: 0),
            snapshot(pid: 200, name: "Slack", cpu: 900_000_000_000, wakeups: 1_000_000),
        ])
        clock.advance(by: 1)
        #expect(await sampler.sample(minimumScore: 1) == [])
    }

    @Test
    func ignoresNegativeDeltasAndNewPIDs() async {
        let provider = MockEnergyProvider([
            snapshot(pid: 100, name: "Chrome", cpu: 5_000_000_000, wakeups: 500),
        ])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()

        // Counters go backwards (PID reuse / wrap) and a brand new process shows up: both are
        // skipped rather than reported as negative or infinite drain.
        provider.set([
            snapshot(pid: 100, name: "Chrome", cpu: 1_000_000_000, wakeups: 100),
            snapshot(pid: 300, name: "Newcomer", cpu: 8_000_000_000, wakeups: 900),
        ])
        clock.advance(by: 1)
        #expect(await sampler.sample(minimumScore: 0) == [])
    }

    @Test
    func resetClearsBaseline() async throws {
        let provider = MockEnergyProvider([snapshot(pid: 100, cpu: 0, wakeups: 0)])
        let clock = TestClock()
        let sampler = EnergySampler(provider: provider, clock: clock.read)

        _ = await sampler.sample()
        provider.set([snapshot(pid: 100, cpu: 1_000_000_000, wakeups: 100)])
        clock.advance(by: 1)
        #expect(await sampler.sample(minimumScore: 0).count == 1)

        // Reopening the popover must not replay two hours of accumulated counters.
        await sampler.reset()
        provider.set([snapshot(pid: 100, cpu: 60_000_000_000, wakeups: 10_000)])
        clock.advance(by: 1)
        #expect(await sampler.sample(minimumScore: 0) == [])

        // The next sample after the fresh baseline behaves normally again.
        provider.set([snapshot(pid: 100, cpu: 61_000_000_000, wakeups: 10_100)])
        clock.advance(by: 1)
        let consumer = try #require(await sampler.sample(minimumScore: 0).first)
        #expect(abs(consumer.cpuPercent - 100) < 0.000_1)
        #expect(abs(consumer.wakeupsPerSecond - 100) < 0.000_1)
    }

    @Test
    func machTimebaseScalesTicksToNanoseconds() {
        // Apple Silicon reports a 24 MHz timebase, so 125/3 means 24 ticks == one microsecond.
        let appleSilicon = MachTimebase(numer: 125, denom: 3)
        #expect(appleSilicon.nanoseconds(fromTicks: 24) == 1_000)
        #expect(appleSilicon.nanoseconds(fromTicks: 0) == 0)

        // Intel-style 1:1 timebase is the identity.
        let identity = MachTimebase(numer: 1, denom: 1)
        #expect(identity.nanoseconds(fromTicks: 1_234_567) == 1_234_567)

        // Absurd inputs saturate instead of trapping.
        let extreme = MachTimebase(numer: UInt32.max, denom: 1)
        #expect(extreme.nanoseconds(fromTicks: UInt64.max) == UInt64.max)
    }

    @Test
    func liveProviderSamplesRealProcesses() {
        let provider = LiveProcessEnergyProvider()
        let snapshots = provider.snapshots()

        // Not every environment has GUI apps, but sampling must never trap or crash.
        for snapshot in snapshots {
            #expect(snapshot.pid > 0)
            #expect(snapshot.pid != ProcessInfo.processInfo.processIdentifier)
            #expect(!snapshot.name.isEmpty)
        }
        // Repeated sampling stays stable and never yields duplicate PIDs.
        let pids = provider.snapshots().map(\.pid)
        #expect(Set(pids).count == pids.count)
    }

    @Test
    func liveSamplerProducesNoFabricatedSpike() async {
        let sampler = EnergySampler()
        #expect(await sampler.sample() == [])
        await sampler.reset()
    }

    private func snapshot(pid: pid_t, bundleIdentifier: String? = nil, name: String = "App",
                          cpu: UInt64, wakeups: UInt64) -> ProcessUsageSnapshot {
        ProcessUsageSnapshot(pid: pid, bundleIdentifier: bundleIdentifier, name: name,
                             cpuTimeNanoseconds: cpu, idleWakeups: wakeups)
    }
}

private final class MockEnergyProvider: ProcessEnergyProvider {
    private let state: OSAllocatedUnfairLock<[ProcessUsageSnapshot]>

    init(_ snapshots: [ProcessUsageSnapshot] = []) {
        state = OSAllocatedUnfairLock(initialState: snapshots)
    }

    func set(_ snapshots: [ProcessUsageSnapshot]) {
        state.withLock { $0 = snapshots }
    }

    func snapshots() -> [ProcessUsageSnapshot] {
        state.withLock { $0 }
    }
}

private final class TestClock: Sendable {
    private let current: OSAllocatedUnfairLock<Date>

    init() {
        current = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000_000))
    }

    var now: Date {
        current.withLock { $0 }
    }

    func advance(by seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }

    @Sendable
    func read() -> Date {
        now
    }
}
