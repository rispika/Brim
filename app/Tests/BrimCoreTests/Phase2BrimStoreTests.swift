@testable import BrimCore
import Foundation
import os
import Testing

@MainActor
struct Phase2BrimStoreTests {
    @Test
    func exposesPhase2StateAndActions() async throws {
        struct State {
            var heatProtectionThreshold: Double = 38.5
            var requests: [String] = []
        }
        let state = OSAllocatedUnfairLock(initialState: State())
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            switch request.startLine {
            case "GET /event HTTP/1.1":
                try connection.write(eventHeaders)
                try connection.writeChunk(":ok\n\n")
                _ = connection.waitForPeerClose()
            case "GET /telemetry HTTP/1.1":
                try connection.writeResponse(phase2TelemetryJSON())
            case "PUT /heat-protection HTTP/1.1":
                let body = try JSONDecoder().decode(HeatProtectionProbe.self, from: request.body)
                state.withLock {
                    $0.heatProtectionThreshold = body.thresholdC ?? 0
                    $0.requests.append(request.startLine)
                }
                try connection.writeResponse(#""heat protection updated""#, status: "201 Created")
            case "GET /schedules HTTP/1.1":
                try connection.writeResponse("[\(scheduleJSON(ruleId: "morning", enabled: true))]")
            case "GET /low-power-mode HTTP/1.1":
                try connection.writeResponse("""
                    {"supported":true,"backendKey":"powermode","batteryActive":true,
                    "acActive":false,"active":true}
                    """)
            case "GET /history?range=24h&maxPoints=360 HTTP/1.1":
                try connection.writeResponse(historyJSON)
            default:
                Issue.record("Unexpected request: \(request.startLine)")
            }
        }
        defer { server.stop() }

        let store = makePhase2Store(path: path)
        defer { store.stop() }
        store.start()
        try await waitUntil { store.connection == .connected && store.snapshot != nil }

        #expect(store.snapshot?.state?.statusMode == .sailing)
        #expect(store.snapshot?.state?.heatProtectionActive == false)
        #expect(store.snapshot?.state?.autoDischargeActive == true)
        #expect(store.snapshot?.state?.lowPowerMode?.active == true)

        let message = await store.setHeatProtection(enabled: true, thresholdC: 40, hysteresisC: 1.5)
        #expect(message == "heat protection updated")
        #expect(state.withLock { $0.heatProtectionThreshold } == 40)
        #expect(state.withLock { $0.requests } == ["PUT /heat-protection HTTP/1.1"])

        await store.loadSchedules()
        #expect(store.schedules.map(\.id) == ["morning"])
        #expect(store.schedules.first?.action == .topUp)

        await store.refreshLowPowerMode()
        #expect(store.lowPowerStatus?.backendKey == "powermode")
        #expect(store.lowPowerStatus?.supported == true)

        await store.loadHistory()
        #expect(store.history?.range == "7d")
        #expect(store.history?.samples.count == 2)

        store.stop()
        #expect(store.schedules.isEmpty)
        #expect(store.lowPowerStatus == nil)
        #expect(store.history == nil)
    }

    private func makePhase2Store(path: String) -> BrimStore {
        BrimStore(client: DaemonClient(socketPath: path), initialBackoff: .milliseconds(25),
                  maximumBackoff: .milliseconds(100), refreshInterval: .milliseconds(40))
    }
}

private struct HeatProtectionProbe: Decodable {
    let enabled: Bool
    let thresholdC: Double?
    let hysteresisC: Double?
}
