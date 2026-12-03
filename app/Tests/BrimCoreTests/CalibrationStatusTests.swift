import BrimCore
import Foundation
import Testing

struct CalibrationStatusTests {
    @Test
    func decodesTargetsWhileHoldingAtFullCharge() throws {
        let data = Data("""
        {
            "phase": "HoldAfterFull",
            "chargePercent": 100,
            "pluggedIn": true,
            "remainingHoldSeconds": 3600,
            "startedAt": "2026-11-22T10:00:00Z",
            "paused": false,
            "canPause": true,
            "canCancel": true,
            "message": "",
            "scheduledAt": "0001-01-01T00:00:00Z",
            "dischargeThreshold": 18,
            "holdDurationMinutes": 90,
            "restoreLimit": 80
        }
        """.utf8)
        let status = try JSONDecoder().decode(CalibrationStatus.self, from: data)

        #expect(status.dischargeThreshold == 18)
        #expect(status.holdDurationMinutes == 90)
        #expect(status.restoreLimit == 80)
        #expect(status.targetPercent == nil)
        #expect(status.chargePercent == 100)
    }

    @Test
    func decodesLegacyPostHoldPayloadWithoutNewTargets() throws {
        let data = Data("""
        {
            "phase": "DischargeAfterHold",
            "chargePercent": 92,
            "pluggedIn": true,
            "remainingHoldSeconds": 0,
            "startedAt": "2026-11-22T10:00:00Z",
            "paused": false,
            "canPause": true,
            "canCancel": true,
            "message": "",
            "targetPercent": 80,
            "scheduledAt": "0001-01-01T00:00:00Z"
        }
        """.utf8)
        let status = try JSONDecoder().decode(CalibrationStatus.self, from: data)

        #expect(status.dischargeThreshold == nil)
        #expect(status.holdDurationMinutes == nil)
        #expect(status.restoreLimit == nil)
        #expect(status.targetPercent == 80)
        #expect(status.chargePercent == 92)
    }
}
