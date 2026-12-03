@testable import BrimCore
import Foundation
import os
import Testing

struct Phase2DaemonClientTests {
    @Test
    func telemetryDecodesEveryPhase2Field() async throws {
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            _ = try connection.readRequest()
            try connection.writeResponse(phase2TelemetryJSON())
        }
        defer { server.stop() }

        let snapshot = try await DaemonClient(socketPath: path).fetchTelemetry()
        let power = try #require(snapshot.power)
        #expect(power.adapter.inputVoltage == 20.5)
        #expect(power.adapter.inputAmperage == 1.5)
        #expect(power.adapter.ratedWatts == 96)
        #expect(power.adapter.ratedVoltage == 20.0)
        #expect(power.adapter.ratedAmperage == 4.8)
        #expect(power.adapter.name == "pd charger")
        #expect(power.adapter.isWireless == false)
        #expect(power.adapter.externalConnected == true)

        #expect(power.battery.cycleCount == 180)
        #expect(power.battery.temperatureC == 31.25)
        #expect(power.battery.voltage == 12.4)
        #expect(power.battery.amperage == -850.0)
        #expect(power.battery.designCapacity == 6000)
        #expect(power.battery.maxCapacity == 5610)
        #expect(power.battery.nominalChargeCapacity == 5700)
        #expect(power.battery.rawCurrentCapacity == 4321)
        #expect(power.battery.systemChargePercent == 77)
        #expect(power.battery.rawChargePercent == 76.5)
        #expect(power.battery.charging == false)
        #expect(power.battery.fullyCharged == false)
        #expect(power.battery.timeRemainingMinutes == 214)

        #expect(power.calculations.acPower == 30.75)
        #expect(power.calculations.batteryPower == -2.5)
        #expect(power.calculations.systemPower == 28.25)
        #expect(power.calculations.healthByMaxCapacity == 95)
        #expect(power.calculations.healthByNominalCapacity == 93)

        let state = try #require(snapshot.state)
        #expect(state.heatProtectionActive == false)
        #expect(state.autoDischargeActive == true)
        #expect(state.batteryTemperatureC == 31.25)
        #expect(state.statusMode == .sailing)

        let lowPower = try #require(state.lowPowerMode)
        #expect(lowPower.supported == true)
        #expect(lowPower.backendKey == "powermode")
        #expect(lowPower.batteryActive == true)
        #expect(lowPower.acActive == false)
        #expect(lowPower.active == true)

        let config = try #require(state.config)
        #expect(config.heatProtectionEnabled == true)
        #expect(config.heatProtectionThresholdC == 38.5)
        #expect(config.heatProtectionHysteresisC == 2.0)
        #expect(config.autoDischarge == true)
        #expect(config.autoDischargeMinBattery == 25)
        #expect(config.turnOffMagSafeLEDOnSleep == true)
        #expect(config.lowPowerModeOnDischarge == true)
        #expect(config.lowPowerModeOnBattery == false)
    }

    @Test(arguments: [
        ("heat_protection", BrimStatusMode.heatProtection),
        ("top_up", BrimStatusMode.topUp),
        ("auto_discharging", BrimStatusMode.autoDischarging),
        ("discharging", BrimStatusMode.discharging),
        ("charging", BrimStatusMode.charging),
        ("sailing", BrimStatusMode.sailing),
        ("holding", BrimStatusMode.holding),
        ("on_battery", BrimStatusMode.onBattery),
        ("disabled", BrimStatusMode.disabled),
        ("calibrating", BrimStatusMode.calibrating),
        ("a-future-mode", BrimStatusMode.unknown),
    ])
    func statusModeDecodesAllRawValues(raw: String, expected: BrimStatusMode) throws {
        let decoded = try JSONDecoder().decode(BrimStatusMode.self, from: Data("\"\(raw)\"".utf8))
        #expect(decoded == expected)
    }

    @Test(arguments: [
        ("set_limit", ScheduleActionType.setLimit),
        ("top_up", ScheduleActionType.topUp),
        ("discharge", ScheduleActionType.discharge),
        ("restore_limit", ScheduleActionType.restoreLimit),
        ("calibrate", ScheduleActionType.calibrate),
        ("low_power_mode", ScheduleActionType.lowPowerMode),
        ("future_action", ScheduleActionType.unknown),
    ])
    func scheduleActionTypeDecodesWithFallback(raw: String, expected: ScheduleActionType) throws {
        let decoded = try JSONDecoder().decode(ScheduleActionType.self, from: Data("\"\(raw)\"".utf8))
        #expect(decoded == expected)
    }

    @Test
    func powerModeAndDisplaySleepDecodeAdditively() throws {
        let legacy = #"{"supported":true,"batteryActive":true,"acActive":false,"active":true}"#
        let legacyResult = try JSONDecoder().decode(LowPowerStatus.self, from: Data(legacy.utf8))
        #expect(legacyResult.currentMode == nil)
        #expect(legacyResult.supportsHighPower == nil)
        #expect(legacyResult.active)

        let modern = """
        {"supported":true,"backendKey":"powermode","batteryActive":true,"acActive":false,"active":false,
        "supportsHighPower":true,"currentMode":"future","batteryMode":"low","acMode":"high"}
        """
        let modernResult = try JSONDecoder().decode(LowPowerStatus.self, from: Data(modern.utf8))
        #expect(modernResult.supportsHighPower == true)
        #expect(modernResult.currentMode == .unknown)
        #expect(modernResult.batteryMode == .low)
        #expect(modernResult.acMode == .high)

        let config = try JSONDecoder().decode(DaemonConfig.self, from: Data(#"{"allowDisplaySleep":false}"#.utf8))
        #expect(config.allowDisplaySleep == false)
    }

    @Test
    func customChargingPowerAndActivityUseDaemonContracts() async throws {
        let path = temporarySocketPath()
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            let body = String(decoding: request.body, as: UTF8.self)
            requests.withLock { $0.append("\(request.startLine) | \(body)") }
            if request.startLine == "GET /events/recent?limit=3 HTTP/1.1" {
                try connection.writeResponse(#"[{"id":"a","ts":1700000000,"category":"top_up","title":"Started"}]"#)
            } else {
                try connection.writeResponse(#""ok""#, status: "201 Created")
            }
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        #expect(try await client.setPowerMode(mode: .high) == "ok")
        #expect(try await client.chargeOnce(target: 92) == "ok")
        #expect(try await client.setAllowDisplaySleep(false) == "ok")
        #expect(try await client.fetchRecentEvents(limit: 3) == [
            ActivityEvent(id: "a", ts: 1_700_000_000, category: "top_up", title: "Started"),
        ])

        let recorded = requests.withLock { $0 }
        #expect(recorded.count == 4)
        #expect(recorded[0].hasPrefix("PUT /low-power-mode HTTP/1.1 | "))
        #expect(recorded[0].contains(#""scope":"all""#))
        #expect(recorded[0].contains(#""mode":"high""#))
        #expect(!recorded[0].contains("enabled"))
        #expect(recorded[1] == #"POST /charge-once/target HTTP/1.1 | {"target":92}"#)
        #expect(recorded[2] == "PUT /allow-display-sleep HTTP/1.1 | false")
        #expect(recorded[3] == "GET /events/recent?limit=3 HTTP/1.1 | ")
    }

    @Test
    func historyQueryEncodesRangeAndDecodesSamples() async throws {
        let path = temporarySocketPath()
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            requests.withLock { $0.append(request.startLine) }
            try connection.writeResponse(historyJSON)
        }
        defer { server.stop() }

        let result = try await DaemonClient(socketPath: path).fetchHistory(range: .sevenDays, maxPoints: 120)
        #expect(requests.withLock { $0 } == ["GET /history?range=7d&maxPoints=120 HTTP/1.1"])
        #expect(result.range == "7d")
        #expect(result.from == 1_700_000_000)
        #expect(result.to == 1_700_600_000)
        #expect(result.samples.count == 2)
        #expect(result.samples[0].id == 1_700_000_000)
        #expect(result.samples[0].charge == 72)
        #expect(result.samples[0].rawCharge == 71.5)
        #expect(result.samples[0].temperatureC == 30.5)
        #expect(result.samples[0].acPower == 0)
        #expect(result.samples[0].batteryPower == -8.25)
        #expect(result.samples[0].systemPower == 8.25)
        #expect(result.samples[0].health == 95)
        #expect(result.samples[0].cycleCount == 180)
        #expect(result.samples[0].upperLimit == 80)
        #expect(result.samples[0].state == "discharging")
        #expect(result.samples[1].rawCharge == nil)
        #expect(result.samples[1].state == nil)
        #expect(result.summary.count == 2)
        #expect(result.summary.minCharge == 71)
        #expect(result.summary.maxCharge == 72)
        #expect(result.summary.avgTempC == 30.75)
        #expect(result.summary.maxTempC == 31.0)
        #expect(result.summary.avgSystemPower == 8.125)
        #expect(result.summary.maxACPower == 30.0)
        #expect(result.summary.latestHealth == 95)
        #expect(result.summary.latestCycles == 181)
    }

    @Test
    func scheduleCrudUsesExpectedVerbsIncludingDelete() async throws {
        let path = temporarySocketPath()
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            let body = String(decoding: request.body, as: UTF8.self)
            requests.withLock { $0.append("\(request.startLine) | \(body)") }
            switch request.startLine {
            case "GET /schedules HTTP/1.1":
                try connection.writeResponse("[\(scheduleJSON(ruleId: "morning", enabled: true))]")
            case "POST /schedules HTTP/1.1":
                try connection.writeResponse(scheduleJSON(ruleId: "generated", enabled: true), status: "201 Created")
            case "PUT /schedules/morning HTTP/1.1":
                try connection.writeResponse(scheduleJSON(ruleId: "morning", enabled: true))
            case "PUT /schedules/morning/enabled HTTP/1.1":
                try connection.writeResponse(scheduleJSON(ruleId: "morning", enabled: false))
            case "DELETE /schedules/morning HTTP/1.1":
                try connection.writeResponse(#""deleted""#)
            default:
                try connection.writeResponse(#""unexpected""#, status: "400 Bad Request")
            }
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        let rules = try await client.fetchSchedules()
        #expect(rules.count == 1)
        #expect(rules[0].id == "morning")
        #expect(rules[0].name == "Morning top up")
        #expect(rules[0].enabled == true)
        #expect(rules[0].cron == "0 8 * * *")
        #expect(rules[0].action == .topUp)
        #expect(rules[0].lowPowerEnabled == true)
        #expect(rules[0].lastError == nil)
        #expect(rules[0].nextRunAt == "2026-12-02T08:00:00Z")

        let created = try await client.upsertSchedule(ScheduleRule(
            name: "Morning top up", cron: "0 8 * * *", action: .topUp
        ))
        #expect(created.id == "generated")

        let updated = try await client.upsertSchedule(ScheduleRule(
            id: "morning", name: "Morning top up", cron: "0 8 * * *", action: .topUp
        ))
        #expect(updated.id == "morning")

        let disabled = try await client.setScheduleEnabled(id: "morning", enabled: false)
        #expect(disabled.enabled == false)

        #expect(try await client.deleteSchedule(id: "morning") == "deleted")

        let recorded = requests.withLock { $0 }
        #expect(recorded.count == 5)
        #expect(recorded[0] == "GET /schedules HTTP/1.1 | ")
        #expect(recorded[1].hasPrefix("POST /schedules HTTP/1.1 | "))
        #expect(recorded[1].contains(#""action":"top_up""#))
        #expect(recorded[2].contains(#""id":"morning""#))
        #expect(recorded[3] == "PUT /schedules/morning/enabled HTTP/1.1 | false")
        #expect(recorded[4] == "DELETE /schedules/morning HTTP/1.1 | ")
    }

    @Test
    func phase2MutationsUseExpectedResourcesAndBodies() async throws {
        let path = temporarySocketPath()
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            let body = String(decoding: request.body, as: UTF8.self)
            requests.withLock { $0.append("\(request.startLine) | \(body)") }
            try connection.writeResponse(#""ok""#, status: "201 Created")
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        #expect(try await client.chargeOnceToLimit() == "ok")
        #expect(try await client.disableFor(duration: "2h") == "ok")
        #expect(try await client.disableAdapterFor(duration: "30m") == "ok")
        #expect(try await client.setHeatProtection(enabled: true, thresholdC: 38.5, hysteresisC: 2) == "ok")
        #expect(try await client.setHeatProtection(enabled: false) == "ok")
        #expect(try await client.setAutoDischarge(enabled: true, minBattery: 25) == "ok")
        #expect(try await client.setMagSafeLED(mode: "always-off") == "ok")
        #expect(try await client.setMagSafeLEDSleepOff(true) == "ok")
        #expect(try await client.setPreventIdleSleep(true) == "ok")
        #expect(try await client.setDisableChargingPreSleep(false) == "ok")
        #expect(try await client.setPreventSystemSleep(true) == "ok")
        #expect(try await client.setPreventSleepOnAdapterDisable(false) == "ok")
        #expect(try await client.setAdapterMode(true) == "ok")
        #expect(try await client.setNoDrain(false) == "ok")
        #expect(try await client.startCalibration() == "ok")
        #expect(try await client.cancelCalibration() == "ok")

        let recorded = requests.withLock { $0 }
        #expect(recorded.count == 16)
        #expect(recorded[0] == "POST /charge-once/limit HTTP/1.1 | ")
        #expect(recorded[1] == #"PUT /disable HTTP/1.1 | "2h""#)
        #expect(recorded[2] == #"PUT /adapter/disable HTTP/1.1 | "30m""#)
        #expect(recorded[3].hasPrefix("PUT /heat-protection HTTP/1.1 | "))
        #expect(recorded[3].contains(#""enabled":true"#))
        #expect(recorded[3].contains(#""thresholdC":38.5"#))
        #expect(recorded[3].contains(#""hysteresisC":2"#))
        #expect(recorded[4].hasPrefix("PUT /heat-protection HTTP/1.1 | "))
        #expect(recorded[4].contains(#""enabled":false"#))
        #expect(recorded[5].hasPrefix("PUT /auto-discharge HTTP/1.1 | "))
        #expect(recorded[5].contains(#""minBattery":25"#))
        #expect(recorded[6] == #"PUT /magsafe-led HTTP/1.1 | "always-off""#)
        #expect(recorded[7] == "PUT /magsafe-led/sleep-off HTTP/1.1 | true")
        #expect(recorded[8] == "PUT /prevent-idle-sleep HTTP/1.1 | true")
        #expect(recorded[9] == "PUT /disable-charging-pre-sleep HTTP/1.1 | false")
        #expect(recorded[10] == "PUT /prevent-system-sleep HTTP/1.1 | true")
        #expect(recorded[11] == "PUT /prevent-sleep-on-adapter-disable HTTP/1.1 | false")
        #expect(recorded[12] == "PUT /adapter-mode HTTP/1.1 | true")
        #expect(recorded[13] == "PUT /no-drain HTTP/1.1 | false")
        #expect(recorded[14] == "POST /calibration/start HTTP/1.1 | ")
        #expect(recorded[15] == "POST /calibration/cancel HTTP/1.1 | ")
    }

    @Test
    func lowPowerModeAndCalibrationSettingsEndpoints() async throws {
        let path = temporarySocketPath()
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            let body = String(decoding: request.body, as: UTF8.self)
            requests.withLock { $0.append("\(request.startLine) | \(body)") }
            if request.startLine == "GET /low-power-mode HTTP/1.1" {
                try connection.writeResponse("""
                    {"supported":true,"backendKey":"lowpowermode","batteryActive":true,
                    "acActive":false,"active":true}
                    """)
            } else {
                try connection.writeResponse(#""ok""#, status: "201 Created")
            }
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        let status = try await client.fetchLowPowerMode()
        #expect(status.supported == true)
        #expect(status.backendKey == "lowpowermode")
        #expect(status.batteryActive == true)
        #expect(status.acActive == false)
        #expect(status.active == true)

        #expect(try await client.setLowPowerMode(enabled: true) == "ok")
        #expect(try await client.setLowPowerMode(scope: "battery", enabled: false) == "ok")
        #expect(try await client.setLowPowerModeAuto(onDischarge: true, onBattery: false) == "ok")
        #expect(try await client.pauseCalibration() == "ok")
        #expect(try await client.resumeCalibration() == "ok")
        #expect(try await client.setCalibrationDischargeThreshold(15) == "ok")
        #expect(try await client.setCalibrationHoldDuration(45) == "ok")

        let recorded = requests.withLock { $0 }
        #expect(recorded[0] == "GET /low-power-mode HTTP/1.1 | ")
        #expect(recorded[1].hasPrefix("PUT /low-power-mode HTTP/1.1 | "))
        #expect(recorded[1].contains(#""scope":"all""#))
        #expect(recorded[2].contains(#""scope":"battery""#))
        #expect(recorded[2].contains(#""enabled":false"#))
        #expect(recorded[3].hasPrefix("PUT /low-power-mode/auto HTTP/1.1 | "))
        #expect(recorded[3].contains(#""onDischarge":true"#))
        #expect(recorded[3].contains(#""onBattery":false"#))
        #expect(recorded[4] == "POST /calibration/pause HTTP/1.1 | ")
        #expect(recorded[5] == "POST /calibration/resume HTTP/1.1 | ")
        #expect(recorded[6] == "PUT /calibration/discharge-threshold HTTP/1.1 | 15")
        #expect(recorded[7] == "PUT /calibration/hold-duration HTTP/1.1 | 45")
    }

    @Test
    func calibrationMutationsDecodeDaemonObjectAckResponses() async throws {
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            switch request.startLine {
            case "POST /calibration/start HTTP/1.1":
                try connection.writeResponse(#"{"ok":true}"#, status: "201 Created")
            case "POST /calibration/pause HTTP/1.1",
                 "POST /calibration/resume HTTP/1.1",
                 "POST /calibration/cancel HTTP/1.1":
                try connection.writeResponse(#"{"ok":true}"#, status: "200 OK")
            default:
                try connection.writeResponse(#"{"unexpected":123}"#, status: "200 OK")
            }
        }
        defer { server.stop() }

        let client = DaemonClient(socketPath: path)
        #expect(try await client.startCalibration() == "ok")
        #expect(try await client.pauseCalibration() == "ok")
        #expect(try await client.resumeCalibration() == "ok")
        #expect(try await client.cancelCalibration() == "ok")

        await #expect(throws: DaemonConnectionError.self) {
            _ = try await client.setLimit(80)
        }
    }

    @Test
    func phase2SSEEventsDecodeAndTriggerTelemetryRefresh() async throws {
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            #expect(try connection.readRequest().startLine == "GET /event HTTP/1.1")
            try connection.write(eventHeaders)
            try connection.writeChunk("event: heat_protection.changed\ndata: "
                + "{\"active\":true,\"temperatureC\":39.5,\"thresholdC\":38.0,\"ts\":2000}\n\n")
            try connection.writeChunk("event: schedule.event\ndata: "
                + "{\"type\":\"fired\",\"ruleId\":\"morning\",\"ruleName\":\"Morning top up\","
                + "\"action\":\"top_up\",\"error\":\"daemon busy\",\"ts\":2001}\n\n")
            _ = connection.waitForPeerClose()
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
        try await waitUntil { received.withLock { $0.count >= 2 } }

        let events = received.withLock { $0 }
        #expect(events.map(\.event) == ["heat_protection.changed", "schedule.event"])
        #expect(events.allSatisfy { $0.updatesTelemetry })

        if case let .heatProtection(change) = try events[0].decodePayload() {
            #expect(change.active == true)
            #expect(change.temperatureC == 39.5)
            #expect(change.thresholdC == 38.0)
            #expect(change.ts == 2000)
        } else {
            Issue.record("Expected a typed heat protection event.")
        }

        if case let .schedule(change) = try events[1].decodePayload() {
            #expect(change.type == "fired")
            #expect(change.ruleId == "morning")
            #expect(change.ruleName == "Morning top up")
            #expect(change.action == "top_up")
            #expect(change.error == "daemon busy")
            #expect(change.ts == 2001)
        } else {
            Issue.record("Expected a typed schedule event.")
        }
        task.cancel()
    }

    @Test
    func existingEventsStillUpdateTelemetryAndUnknownEventsDoNot() throws {
        let known = ["state.changed", "calibration.phase", "calibration.action", "charge-once.action",
                     "heat_protection.changed", "schedule.event"]
        for name in known {
            #expect(DaemonEvent(event: name, data: Data()).updatesTelemetry)
        }
        #expect(!DaemonEvent(event: "something.else", data: Data()).updatesTelemetry)
    }
}

func phase2TelemetryJSON() -> String {
    """
    {
      "power": {
        "Adapter": {
          "InputVoltage": 20.5, "InputAmperage": 1.5, "RatedWatts": 96, "RatedVoltage": 20.0,
          "RatedAmperage": 4.8, "Name": "pd charger", "IsWireless": false, "ExternalConnected": true,
          "ActivePDIndex": 2,
          "PDProfiles": [
            {"VoltageV": 5.0, "MaxCurrentA": 3.0, "Watts": 15},
            {"VoltageV": 20.0, "MaxCurrentA": 4.8, "Watts": 96, "Active": true}
          ]
        },
        "Battery": {
          "CycleCount": 180, "DesignCycleCount": 1000, "TemperatureC": 31.25, "Voltage": 12.4, "Amperage": -850.0,
          "DesignCapacity": 6000, "MaxCapacity": 5610, "NominalChargeCapacity": 5700,
          "RawCurrentCapacity": 4321, "SystemChargePercent": 77, "RawChargePercent": 76.5,
          "Charging": false, "FullyCharged": false, "TimeRemainingMinutes": 214,
          "DeviceName": "bq40z651", "Manufacturer": "ATL", "CellCount": 3,
          "CellVoltagesMV": [4096, 4095, 4095], "CellImbalanceMV": 1, "InternalResistanceMOhm": 39,
          "LifetimeOperatingMinutes": 18353
        },
        "Calculations": {
          "ACPower": 30.75, "BatteryPower": -2.5, "SystemPower": 28.25,
          "HealthByMaxCapacity": 95, "HealthByNominalCapacity": 93,
          "AdapterEfficiencyPercent": 99.4, "EfficiencyLossW": 0.18,
          "WearPercent": 6.5, "CycleUsagePercent": 18.0
        }
      },
      "calibration": {
        "phase": "Idle", "chargePercent": 77, "pluggedIn": false, "remainingHoldSeconds": 0,
        "startedAt": "0001-01-01T00:00:00Z", "paused": false, "canPause": false, "canCancel": false,
        "message": "", "scheduledAt": "0001-01-01T00:00:00Z"
      },
      "state": {
        "currentCharge": 77, "pluggedIn": false, "charging": false, "adapterEnabled": true,
        "upperLimit": 80, "lowerLimit": 75, "chargeControlMode": "native",
        "capabilities": {
          "chargingControl": true, "chargeControlMode": "native", "nativeExactTargets": false,
          "supportedLimits": [60, 80, 100], "sleepHooks": false, "magSafeLED": true,
          "adapterControl": true, "calibration": true
        },
        "config": {
          "limit": 80, "lowerLimitDelta": 5, "controlMagSafeLED": "disabled",
          "heatProtectionEnabled": true, "heatProtectionThresholdC": 38.5,
          "heatProtectionHysteresisC": 2.0, "autoDischarge": true, "autoDischargeMinBattery": 25,
          "turnOffMagSafeLEDOnSleep": true, "lowPowerModeOnDischarge": true,
          "lowPowerModeOnBattery": false
        },
        "heatProtectionActive": false, "autoDischargeActive": true, "batteryTemperatureC": 31.25,
        "lowPowerMode": {
          "supported": true, "backendKey": "powermode", "batteryActive": true,
          "acActive": false, "active": true
        },
        "statusMode": "sailing",
        "version": "1.0.0", "updatedAt": "2026-12-01T04:56:00.123456789Z"
      }
    }
    """
}

let historyJSON = """
{
  "range": "7d",
  "from": 1700000000,
  "to": 1700600000,
  "samples": [
    {
      "ts": 1700000000, "charge": 72, "rawCharge": 71.5, "temperatureC": 30.5,
      "acPower": 0, "batteryPower": -8.25, "systemPower": 8.25, "health": 95,
      "cycleCount": 180, "upperLimit": 80, "state": "discharging"
    },
    {
      "ts": 1700000300, "charge": 71,
      "acPower": 0, "batteryPower": -8, "systemPower": 8
    }
  ],
  "summary": {
    "count": 2, "minCharge": 71, "maxCharge": 72, "avgTempC": 30.75, "maxTempC": 31.0,
    "avgSystemPower": 8.125, "maxACPower": 30.0, "latestHealth": 95, "latestCycles": 181
  }
}
"""

func scheduleJSON(ruleId: String, enabled: Bool) -> String {
    """
    {
      "id": "\(ruleId)", "name": "Morning top up", "enabled": \(enabled), "cron": "0 8 * * *",
      "action": "top_up", "lowPowerEnabled": true, "nextRunAt": "2026-12-02T08:00:00Z"
    }
    """
}
