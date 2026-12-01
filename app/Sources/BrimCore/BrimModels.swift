import Foundation

public enum ChargeControlMode: String, Codable, Sendable {
    case unsupported, legacy, firmware, native, adapter, unknown

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = Self(rawValue: try container.decode(String.self)) ?? .unknown
    }
}

public struct Capabilities: Codable, Sendable {
    public let chargingControl: Bool
    public let chargeControlMode: ChargeControlMode
    public let nativeExactTargets: Bool?
    public let supportedLimits: [Int]?
    public let sleepHooks: Bool
    public let magSafeLED: Bool
    public let adapterControl: Bool
    public let calibration: Bool
}

public struct DaemonConfig: Codable, Sendable {
    public let limit: Int?
    public let lowerLimitDelta: Int?
    public let preventIdleSleep: Bool?
    public let disableChargingPreSleep: Bool?
    public let preventSystemSleep: Bool?
    public let preventSleepOnAdapterDisable: Bool?
    public let allowNonRootAccess: Bool?
    public let adapterMode: Bool?
    public let noDrain: Bool?
    public let controlMagSafeLED: String?
    public let calibrationDischargeThreshold: Int?
    public let calibrationHoldDurationMinutes: Int?
    public let cron: String?
    public let disableUntil: String?
    public let preDisableLimit: Int?
    public let adapterDisableUntil: String?
    public let chargeOnceTarget: Int?
}

public struct PowerTelemetry: Codable, Sendable {
    public struct Adapter: Codable, Sendable {
        public let inputVoltage: Double
        public let inputAmperage: Double

        private enum CodingKeys: String, CodingKey {
            case inputVoltage = "InputVoltage"
            case inputAmperage = "InputAmperage"
        }
    }

    public struct Battery: Codable, Sendable {
        public let cycleCount: Int

        private enum CodingKeys: String, CodingKey {
            case cycleCount = "CycleCount"
        }
    }

    public struct Calculations: Codable, Sendable {
        public let acPower: Double
        public let batteryPower: Double
        public let systemPower: Double
        public let healthByMaxCapacity: Int

        private enum CodingKeys: String, CodingKey {
            case acPower = "ACPower"
            case batteryPower = "BatteryPower"
            case systemPower = "SystemPower"
            case healthByMaxCapacity = "HealthByMaxCapacity"
        }
    }

    public let adapter: Adapter
    public let battery: Battery
    public let calculations: Calculations

    private enum CodingKeys: String, CodingKey {
        case adapter = "Adapter"
        case battery = "Battery"
        case calculations = "Calculations"
    }
}

public struct CalibrationStatus: Codable, Sendable {
    public let phase: String
    public let chargePercent: Int
    public let pluggedIn: Bool
    public let remainingHoldSeconds: Int
    public let startedAt: String
    public let paused: Bool
    public let canPause: Bool
    public let canCancel: Bool
    public let message: String
    public let targetPercent: Int?
    public let scheduledAt: String
}

public struct TelemetryState: Codable, Sendable {
    public let currentCharge: Int?
    public let pluggedIn: Bool?
    public let charging: Bool?
    public let adapterEnabled: Bool?
    public let upperLimit: Int
    public let lowerLimit: Int
    public let chargeControlMode: ChargeControlMode
    public let capabilities: Capabilities
    public let config: DaemonConfig?
    public let version: String
    public let updatedAt: String
}

public struct TelemetrySnapshot: Codable, Sendable {
    public let power: PowerTelemetry?
    public let calibration: CalibrationStatus?
    public let state: TelemetryState?
}

public struct StateChangedEvent: Codable, Sendable {
    public let reason: String
    public let ts: Int64
}

public struct CalibrationPhaseEvent: Codable, Sendable {
    public let from: String
    public let to: String
    public let message: String?
    public let ts: Int64
}

public struct CalibrationActionEvent: Codable, Sendable {
    public let action: String
    public let message: String?
    public let ts: Int64
}

public struct ChargeOnceActionEvent: Codable, Sendable {
    public let action: String
    public let target: Int
    public let message: String?
    public let ts: Int64
}

public struct DaemonEvent: Sendable {
    public enum Payload: Sendable {
        case stateChanged(StateChangedEvent)
        case calibrationPhase(CalibrationPhaseEvent)
        case calibrationAction(CalibrationActionEvent)
        case chargeOnceAction(ChargeOnceActionEvent)
        case unknown
    }

    public let event: String
    public let data: Data

    public func decodePayload() throws -> Payload {
        switch event {
        case "state.changed": .stateChanged(try decode(StateChangedEvent.self, from: data))
        case "calibration.phase": .calibrationPhase(try decode(CalibrationPhaseEvent.self, from: data))
        case "calibration.action": .calibrationAction(try decode(CalibrationActionEvent.self, from: data))
        case "charge-once.action": .chargeOnceAction(try decode(ChargeOnceActionEvent.self, from: data))
        default: .unknown
        }
    }

    var updatesTelemetry: Bool {
        switch event {
        case "state.changed", "calibration.phase", "calibration.action", "charge-once.action": true
        default: false
        }
    }
}

func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
    do {
        return try JSONDecoder().decode(type, from: data)
    } catch {
        throw DaemonConnectionError.decodingError(String(describing: error))
    }
}

public enum DaemonConnectionError: Error, Equatable, Sendable, LocalizedError {
    case daemonNotRunning
    case permissionDenied
    case httpError(statusCode: Int, message: String)
    case decodingError(String)
    case transportError(String)

    public var errorDescription: String? {
        switch self {
        case .daemonNotRunning: "The Brim daemon is not running or its socket is missing."
        case .permissionDenied: "Permission denied while accessing the Brim daemon socket."
        case let .httpError(status, message): "HTTP \(status) — \(message)"
        case let .decodingError(message): "Could not decode the daemon response. \(message)"
        case let .transportError(message): message
        }
    }
}
