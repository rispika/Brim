@testable import BrimCore
import Darwin
import Foundation
import os
import Testing

@MainActor
struct BrimStoreTests {
    @Test
    func refreshesForDaemonEventsAndReconnectsAfterRestart() async throws {
        let path = temporarySocketPath()
        let charge = OSAllocatedUnfairLock(initialState: 72)
        let trigger = DispatchSemaphore(value: 0)
        let closed = OSAllocatedUnfairLock(initialState: false)
        let first = try MockUnixServer(path: path) { connection in
            switch try connection.readRequest().startLine {
            case "GET /event HTTP/1.1":
                try connection.write(eventHeaders)
                try connection.writeChunk("retry: 50\n:ok\n\n")
                // The test signals after initial telemetry or during deferred cleanup.
                trigger.wait()
                try connection.writeChunk("event: future.event\ndata: {}\n\n")
                try connection.writeChunk("event: state.changed\ndata: {\"reason\":\"battery\",\"ts\":1000}\n\n")
                _ = connection.waitForPeerClose()
            case "GET /telemetry HTTP/1.1":
                try connection.writeResponse(telemetryJSON(charge: charge.withLock { $0 }))
            default:
                Issue.record("Unexpected request.")
            }
        }
        defer {
            trigger.signal()
            first.stop()
        }

        let store = makeStore(path: path)
        defer { store.stop() }
        var receivedEvents: [String] = []
        store.onDaemonEvent = { receivedEvents.append($0.event) }
        store.start()
        try await waitUntil { store.connection == .connected && store.snapshot?.state?.currentCharge == 72 }
        #expect(store.availableLimits == [60, 80, 100])

        charge.withLock { $0 = 74 }
        trigger.signal()
        try await waitUntil { store.snapshot?.state?.currentCharge == 74 }
        #expect(receivedEvents == ["future.event", "state.changed"])
        first.stop()
        try await waitUntil { store.connection == .daemonNotRunning && store.snapshot == nil }

        let replacement = try MockUnixServer(path: path) { connection in
            switch try connection.readRequest().startLine {
            case "GET /event HTTP/1.1":
                try connection.write(eventHeaders)
                try connection.writeChunk(":ok\n\n")
                let peerClosed = connection.waitForPeerClose()
                closed.withLock { $0 = peerClosed }
            case "GET /telemetry HTTP/1.1":
                try connection.writeResponse(telemetryJSON(charge: 76))
            default:
                Issue.record("Unexpected request.")
            }
        }
        defer { replacement.stop() }
        try await waitUntil { store.connection == .connected && store.snapshot?.state?.currentCharge == 76 }

        store.stop()
        try await waitUntil { closed.withLock { $0 } }
        #expect(store.connection == .connecting)
        #expect(store.snapshot == nil)
    }

    @Test
    func debouncesSupportedLimitsAndRefreshesWhilePopoverIsOpen() async throws {
        struct Readings {
            var charge = 72
            var limit = 80
            var writes: [Int] = []
        }
        let readings = OSAllocatedUnfairLock(initialState: Readings())
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            switch request.startLine {
            case "GET /event HTTP/1.1":
                try connection.write(eventHeaders)
                try connection.writeChunk(":ok\n\n")
                _ = connection.waitForPeerClose()
            case "GET /telemetry HTTP/1.1":
                let current = readings.withLock { $0 }
                try connection.writeResponse(telemetryJSON(charge: current.charge, limit: current.limit))
            case "PUT /limit HTTP/1.1":
                let limit = try JSONDecoder().decode(Int.self, from: request.body)
                readings.withLock {
                    $0.limit = limit
                    $0.writes.append(limit)
                }
                try connection.writeResponse(#""ok""#, status: "201 Created")
            default:
                Issue.record("Unexpected request.")
            }
        }
        defer { server.stop() }

        let store = makeStore(path: path)
        defer { store.stop() }
        store.start()
        try await waitUntil { store.connection == .connected }
        store.scheduleLimit(60)
        store.scheduleLimit(100)
        store.scheduleLimit(71)
        #expect(store.pendingLimit == 100)
        try await waitUntil { store.snapshot?.state?.upperLimit == 100 && store.pendingLimit == nil }
        #expect(readings.withLock { $0.writes } == [100])

        readings.withLock { $0.charge = 75 }
        store.setPopoverOpen(true)
        try await waitUntil { store.snapshot?.state?.currentCharge == 75 }
        readings.withLock { $0.charge = 77 }
        try await waitUntil { store.snapshot?.state?.currentCharge == 77 }
        store.setPopoverOpen(false)
    }

    private func makeStore(path: String) -> BrimStore {
        BrimStore(client: DaemonClient(socketPath: path), initialBackoff: .milliseconds(25),
                  maximumBackoff: .milliseconds(100), refreshInterval: .milliseconds(40))
    }
}
