@testable import BrimCore
import Foundation
import os
import Testing

struct DaemonClientTests {
    @Test func forbiddenIsPermissionDenied() async throws {
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            _ = try connection.readRequest()
            try connection.writeResponse("Forbidden", status: "403 Forbidden")
        }
        defer { server.stop() }
        await #expect(throws: DaemonConnectionError.permissionDenied) {
            try await DaemonClient(socketPath: path).fetchTelemetry()
        }
    }

    @Test(arguments: [false, true])
    func telemetryDecodesWithEitherHTTPFraming(chunked: Bool) async throws {
        let path = temporarySocketPath()
        let body = telemetryJSON(charge: 72)
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            #expect(request.startLine == "GET /telemetry HTTP/1.1")
            #expect(request.headers["host"] == "unix")
            #expect(request.headers["connection"] == "close")
            if chunked {
                try connection.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: Chunked\r\n\r\n")
                let midpoint = body.index(body.startIndex, offsetBy: body.count / 2)
                try connection.writeChunk(String(body[..<midpoint]))
                try connection.writeChunk(String(body[midpoint...]))
                try connection.write("0\r\nServer-Timing: total\r\n\r\n")
            } else {
                try connection.writeResponse(body)
            }
            #expect(connection.waitForPeerClose())
        }
        defer { server.stop() }

        let snapshot = try await DaemonClient(socketPath: path).fetchTelemetry()
        let state = try #require(snapshot.state)
        #expect(state.currentCharge == 72)
        #expect(state.pluggedIn == true)
        #expect(state.charging == false)
        #expect(state.adapterEnabled == true)
        #expect(state.upperLimit == 80)
        #expect(state.lowerLimit == 75)
        #expect(state.chargeControlMode == .native)
        #expect(state.capabilities.nativeExactTargets == false)
        #expect(state.capabilities.supportedLimits == [60, 80, 100])
        #expect(state.capabilities.profileLimits == [60, 80, 100])
        #expect(state.capabilities.readyTargets(above: 80) == [100])
        #expect(state.capabilities.readyTargets(above: 100).isEmpty)
        #expect(state.config?.limit == 80)
        #expect(state.config?.controlMagSafeLED == "disabled")
        #expect(state.config?.disableUntil == nil)
        #expect(state.version == "1.0.0")
        #expect(state.updatedAt == "2026-12-01T04:56:00.123456789Z")
        #expect(snapshot.power?.adapter.inputVoltage == 20.5)
        #expect(snapshot.power?.battery.cycleCount == 180)
        #expect(snapshot.power?.calculations.acPower == 30.75)
        #expect(snapshot.power?.calculations.batteryPower == -2.5)
        #expect(snapshot.power?.calculations.systemPower == 28.25)
        #expect(snapshot.power?.calculations.healthByMaxCapacity == 95)
        #expect(snapshot.calibration?.phase == "Idle")
        #expect(snapshot.calibration?.targetPercent == nil)
    }

    @Test
    func telemetryAcceptsOmittedLiveFieldsAndUnknownMode() async throws {
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            _ = try connection.readRequest()
            try connection.writeResponse("""
                {"state":{"upperLimit":80,"lowerLimit":75,"chargeControlMode":"future-mode",
                "capabilities":{"chargingControl":true,"chargeControlMode":"future-mode",
                "sleepHooks":false,"magSafeLED":false,"adapterControl":false,"calibration":false},
                "version":"1.0.0","updatedAt":"2026-12-01T04:56:00Z"}}
                """)
        }
        defer { server.stop() }

        let snapshot = try await DaemonClient(socketPath: path).fetchTelemetry()
        let state = try #require(snapshot.state)
        #expect(state.chargeControlMode == .unknown)
        #expect(state.capabilities.chargeControlMode == .unknown)
        #expect(state.currentCharge == nil)
        #expect(state.pluggedIn == nil)
        #expect(state.charging == nil)
        #expect(state.adapterEnabled == nil)
        #expect(state.config == nil)
    }

    @Test
    func mutationsUseDaemonRequestAndResponseShapes() async throws {
        let path = temporarySocketPath()
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            let body = String(decoding: request.body, as: UTF8.self)
            requests.withLock { $0.append("\(request.startLine) | \(body)") }
            if !request.body.isEmpty { #expect(request.headers["content-type"] == "application/json") }
            if body == "5", request.startLine.hasPrefix("PUT /limit ") {
                try connection.writeResponse(#""limit must be between 10 and 100""#, status: "400 Bad Request")
            } else {
                try connection.writeResponse(#""ok""#, status: "201 Created")
            }
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        #expect(try await client.setLimit(80) == "ok")
        await #expect(throws: DaemonConnectionError.httpError(
            statusCode: 400, message: "limit must be between 10 and 100"
        )) {
            try await client.setLimit(5)
        }
        #expect(try await client.setLowerLimitDelta(5) == "ok")
        #expect(try await client.setAdapter(enabled: true) == "ok")
        #expect(try await client.chargeOnceToFull() == "ok")
        #expect(try await client.cancelChargeOnce() == "ok")
        #expect(try await client.changeCalibrationSchedule(.set("0 9 * * 1")) == "ok")
        #expect(try await client.changeCalibrationSchedule(.postponeHour) == "ok")
        #expect(try await client.changeCalibrationSchedule(.skip) == "ok")
        #expect(try await client.setLowPowerModeAuto(belowPercent: 30) == "ok")
        #expect(requests.withLock { $0 } == [
            "PUT /limit HTTP/1.1 | 80",
            "PUT /limit HTTP/1.1 | 5",
            "PUT /lower-limit-delta HTTP/1.1 | 5",
            "PUT /adapter HTTP/1.1 | true",
            "POST /charge-once/full HTTP/1.1 | ",
            "POST /charge-once/cancel HTTP/1.1 | ",
            "PUT /schedule HTTP/1.1 | \"0 9 * * 1\"",
            "PUT /schedule/postpone HTTP/1.1 | \"1h\"",
            "PUT /schedule/skip HTTP/1.1 | ",
            "PUT /low-power-mode/auto HTTP/1.1 | {\"belowPercent\":30}",
        ])
    }

    @Test
    func streamsChunkedSSEAndClosesTheSocketOnCancellation() async throws {
        let path = temporarySocketPath()
        let peerClosed = OSAllocatedUnfairLock(initialState: false)
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            #expect(request.startLine == "GET /event HTTP/1.1")
            #expect(request.headers["connection"] == "keep-alive")
            #expect(request.headers["accept"] == "text/event-stream")
            try connection.write(eventHeaders)
            try connection.writeChunk("retry: 2500\r\n:ping\r\n\r\nevent: state.chan")
            try connection.writeChunk("ged\r\ndata: {\"reason\":\"limit\",\r")
            try connection.writeChunk("\ndata: \"ts\":123}\r\n\r\n:ping\n\nevent: calibration.phase\n")
            try connection.writeChunk("data: {\"from\":\"Idle\",\"to\":\"Hold\",\"ts\":124}\n\n")
            try connection.writeChunk("event: calibration.action\ndata: {\"action\":\"Start\",\"ts\":125}\n\n")
            try connection.writeChunk("event: charge-once.action\ndata: {\"action\":\"start\",\"target\":100,\"ts\":126}\n\n")
            let closed = connection.waitForPeerClose()
            peerClosed.withLock { $0 = closed }
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        let received = OSAllocatedUnfairLock(initialState: [DaemonEvent]())
        let task = Task {
            for try await event in client.eventStream() {
                received.withLock { $0.append(event) }
            }
        }
        defer { task.cancel() }
        try await waitUntil { received.withLock { $0.count >= 4 } }
        let events = received.withLock { $0 }
        #expect(events.map(\.event) == ["state.changed", "calibration.phase", "calibration.action", "charge-once.action"])
        if case let .stateChanged(change) = try events[0].decodePayload() {
            #expect(change.reason == "limit")
            #expect(change.ts == 123)
        } else {
            Issue.record("Expected a typed state change.")
        }
        if case let .calibrationPhase(change) = try events[1].decodePayload() {
            #expect(change.from == "Idle")
            #expect(change.to == "Hold")
        } else {
            Issue.record("Expected a typed calibration phase.")
        }
        if case let .calibrationAction(change) = try events[2].decodePayload() {
            #expect(change.action == "Start")
        } else {
            Issue.record("Expected a typed calibration action.")
        }
        if case let .chargeOnceAction(change) = try events[3].decodePayload() {
            #expect(change.target == 100)
        } else {
            Issue.record("Expected a typed charge-once action.")
        }
        task.cancel()
        try await waitUntil { peerClosed.withLock { $0 } }
        try await task.value
    }

    @Test
    func missingSocketMapsToDaemonNotRunning() async {
        let client = DaemonClient(socketPath: temporarySocketPath())
        await #expect(throws: DaemonConnectionError.daemonNotRunning) {
            try await client.fetchTelemetry()
        }
    }

    @Test
    func unaryCancellationClosesTheSocketWhileWaitingForHeaders() async throws {
        let path = temporarySocketPath()
        let requestRead = OSAllocatedUnfairLock(initialState: false)
        let peerClosed = OSAllocatedUnfairLock(initialState: false)
        let server = try MockUnixServer(path: path) { connection in
            _ = try connection.readRequest()
            requestRead.withLock { $0 = true }
            let closed = connection.waitForPeerClose()
            peerClosed.withLock { $0 = closed }
        }
        defer { server.stop() }

        let task = Task { try await DaemonClient(socketPath: path).fetchTelemetry() }
        defer { task.cancel() }
        try await waitUntil { requestRead.withLock { $0 } }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        try await waitUntil { peerClosed.withLock { $0 } }
    }
}

let eventHeaders = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nTransfer-Encoding: chunked\r\n\r\n"

func telemetryJSON(charge: Int, limit: Int = 80) -> String {
    """
    {
      "power": {
        "Adapter": { "InputVoltage": 20.5, "InputAmperage": 1.5 },
        "Battery": { "CycleCount": 180 },
        "Calculations": { "ACPower": 30.75, "BatteryPower": -2.5, "SystemPower": 28.25, "HealthByMaxCapacity": 95 }
      },
      "calibration": {
        "phase": "Idle", "chargePercent": \(charge), "pluggedIn": true, "remainingHoldSeconds": 0,
        "startedAt": "0001-01-01T00:00:00Z", "paused": false, "canPause": false, "canCancel": false,
        "message": "", "scheduledAt": "0001-01-01T00:00:00Z"
      },
      "state": {
        "currentCharge": \(charge), "pluggedIn": true, "charging": false, "adapterEnabled": true,
        "upperLimit": \(limit), "lowerLimit": \(limit - 5), "chargeControlMode": "native",
        "capabilities": {
          "chargingControl": true, "chargeControlMode": "native", "nativeExactTargets": false,
          "supportedLimits": [60, 80, 100], "sleepHooks": false, "magSafeLED": true,
          "adapterControl": false, "calibration": true
        },
        "config": { "limit": \(limit), "lowerLimitDelta": 5, "controlMagSafeLED": "disabled" },
        "version": "1.0.0", "updatedAt": "2026-12-01T04:56:00.123456789Z"
      }
    }
    """
}
