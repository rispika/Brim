import Foundation

public enum ChargeControlMode: String, Codable, Sendable {
    case unsupported, legacy, firmware, native, adapter, unknown

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = Self(rawValue: try container.decode(String.self)) ?? .unknown
    }
}

public struct Capabilities: Codable, Sendable {
    public var smcKeys: [String: Bool]? = nil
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
    public let allowDisplaySleep: Bool?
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
    public let heatProtectionEnabled: Bool?
    public let heatProtectionThresholdC: Double?
    public let heatProtectionHysteresisC: Double?
    public let autoDischarge: Bool?
    public let autoDischargeMinBattery: Int?
    public let turnOffMagSafeLEDOnSleep: Bool?
    public let lowPowerModeOnDischarge: Bool?
    public let lowPowerModeOnBattery: Bool?
    public let lowPowerModeBelowPercent: Int?
}

public enum PowerMode: String, Codable, Sendable, CaseIterable {
    case low, automatic, high, unknown

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = Self(rawValue: try container.decode(String.self)) ?? .unknown
    }
}

public struct LowPowerStatus: Codable, Sendable {
    public let supported: Bool
    public let backendKey: String?
    public let batteryActive: Bool
    public let acActive: Bool
    public let active: Bool
    public let supportsHighPower: Bool?
    public let currentMode: PowerMode?
    public let batteryMode: PowerMode?
    public let acMode: PowerMode?

    public init(supported: Bool, backendKey: String? = nil, batteryActive: Bool = false,
                acActive: Bool = false, active: Bool = false, supportsHighPower: Bool? = nil,
                currentMode: PowerMode? = nil, batteryMode: PowerMode? = nil, acMode: PowerMode? = nil) {
        self.supported = supported
        self.backendKey = backendKey
        self.batteryActive = batteryActive
        self.acActive = acActive
        self.active = active
        self.supportsHighPower = supportsHighPower
        self.currentMode = currentMode
        self.batteryMode = batteryMode
        self.acMode = acMode
    }
}

public struct ActivityEvent: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let ts: Int64
    public let category: String
    public let title: String
    public let detail: String?

    public init(id: String, ts: Int64, category: String, title: String, detail: String? = nil) {
        self.id = id
        self.ts = ts
        self.category = category
        self.title = title
        self.detail = detail
    }
}

public enum BrimStatusMode: String, Codable, Sendable {
    case calibrating
    case heatProtection = "heat_protection"
    case topUp = "top_up"
    case autoDischarging = "auto_discharging"
    case discharging
    case charging
    case sailing
    case holding
    case onBattery = "on_battery"
    case disabled
    case unknown

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = Self(rawValue: try container.decode(String.self)) ?? .unknown
    }
}

public struct PDProfile: Codable, Sendable, Equatable, Identifiable {
    public let voltageV: Double
    public let maxCurrentA: Double
    public let watts: Int
    public let active: Bool?

    public var id: String { "\(voltageV)-\(maxCurrentA)-\(watts)" }

    private enum CodingKeys: String, CodingKey {
        case voltageV = "VoltageV"
        case maxCurrentA = "MaxCurrentA"
        case watts = "Watts"
        case active = "Active"
    }
}

public struct PowerTelemetry: Codable, Sendable {
    public struct Adapter: Codable, Sendable {
        public let inputVoltage: Double
        public let inputAmperage: Double
        public let ratedWatts: Int?
        public let ratedVoltage: Double?
        public let ratedAmperage: Double?
        public let name: String?
        public let isWireless: Bool?
        public let externalConnected: Bool?
        public let pdProfiles: [PDProfile]?
        public let activePDIndex: Int?
        public let pmuConfiguredMA: Int?
        public let chargerID: Int?
        public let slowChargingReason: Int?
        public let notChargingReason: Int?

        private enum CodingKeys: String, CodingKey {
            case inputVoltage = "InputVoltage"
            case inputAmperage = "InputAmperage"
            case ratedWatts = "RatedWatts"
            case ratedVoltage = "RatedVoltage"
            case ratedAmperage = "RatedAmperage"
            case name = "Name"
            case isWireless = "IsWireless"
            case externalConnected = "ExternalConnected"
            case pdProfiles = "PDProfiles"
            case activePDIndex = "ActivePDIndex"
            case pmuConfiguredMA = "PMUConfiguredMA"
            case chargerID = "ChargerID"
            case slowChargingReason = "SlowChargingReason"
            case notChargingReason = "NotChargingReason"
        }
    }

    public struct Battery: Codable, Sendable {
        public let cycleCount: Int
        public let designCycleCount: Int?
        public let temperatureC: Double?
        public let voltage: Double?
        public let amperage: Double?
        public let designCapacity: Int?
        public let maxCapacity: Int?
        public let nominalChargeCapacity: Int?
        public let rawCurrentCapacity: Int?
        public let systemChargePercent: Int?
        public let rawChargePercent: Double?
        public let charging: Bool?
        public let fullyCharged: Bool?
        public let timeRemainingMinutes: Int?
        public let deviceName: String?
        public let manufacturer: String?
        public let serial: String?
        public let cellCount: Int?
        public let cellVoltagesMV: [Int]?
        public let cellImbalanceMV: Int?
        public let internalResistanceMOhm: Int?
        public let permanentFailureStatus: Int?
        public let cellDisconnectCount: Int?
        public let packReserveMAh: Int?
        public let dailyMinSoc: Int?
        public let dailyMaxSoc: Int?
        public let chargingTargetVoltageV: Double?
        public let timeChargingThermallyLimitedSec: Int?
        public let lifetimeOperatingMinutes: Int?
        public let lifetimeMinTempC: Double?
        public let lifetimeAvgTempC: Double?
        public let lifetimeMaxTempC: Double?
        public let lifetimeMinPackVoltageV: Double?
        public let lifetimeMaxPackVoltageV: Double?
        public let lifetimeMaxChargeCurrentA: Double?
        public let lifetimeMaxDischargeCurrentA: Double?

        private enum CodingKeys: String, CodingKey {
            case cycleCount = "CycleCount"
            case designCycleCount = "DesignCycleCount"
            case temperatureC = "TemperatureC"
            case voltage = "Voltage"
            case amperage = "Amperage"
            case designCapacity = "DesignCapacity"
            case maxCapacity = "MaxCapacity"
            case nominalChargeCapacity = "NominalChargeCapacity"
            case rawCurrentCapacity = "RawCurrentCapacity"
            case systemChargePercent = "SystemChargePercent"
            case rawChargePercent = "RawChargePercent"
            case charging = "Charging"
            case fullyCharged = "FullyCharged"
            case timeRemainingMinutes = "TimeRemainingMinutes"
            case deviceName = "DeviceName"
            case manufacturer = "Manufacturer"
            case serial = "Serial"
            case cellCount = "CellCount"
            case cellVoltagesMV = "CellVoltagesMV"
            case cellImbalanceMV = "CellImbalanceMV"
            case internalResistanceMOhm = "InternalResistanceMOhm"
            case permanentFailureStatus = "PermanentFailureStatus"
            case cellDisconnectCount = "CellDisconnectCount"
            case packReserveMAh = "PackReserveMAh"
            case dailyMinSoc = "DailyMinSoc"
            case dailyMaxSoc = "DailyMaxSoc"
            case chargingTargetVoltageV = "ChargingTargetVoltageV"
            case timeChargingThermallyLimitedSec = "TimeChargingThermallyLimitedSec"
            case lifetimeOperatingMinutes = "LifetimeOperatingMinutes"
            case lifetimeMinTempC = "LifetimeMinTempC"
            case lifetimeAvgTempC = "LifetimeAvgTempC"
            case lifetimeMaxTempC = "LifetimeMaxTempC"
            case lifetimeMinPackVoltageV = "LifetimeMinPackVoltageV"
            case lifetimeMaxPackVoltageV = "LifetimeMaxPackVoltageV"
            case lifetimeMaxChargeCurrentA = "LifetimeMaxChargeCurrentA"
            case lifetimeMaxDischargeCurrentA = "LifetimeMaxDischargeCurrentA"
        }
    }

    public struct Calculations: Codable, Sendable {
        public let acPower: Double
        public let batteryPower: Double
        public let systemPower: Double
        public let healthByMaxCapacity: Int
        public let healthByNominalCapacity: Int?
        public let efficiencyLossW: Double?
        public let adapterEfficiencyPercent: Double?
        public let designEnergyWh: Double?
        public let maxEnergyWh: Double?
        public let currentEnergyWh: Double?
        public let wearPercent: Double?
        public let cycleUsagePercent: Double?

        private enum CodingKeys: String, CodingKey {
            case acPower = "ACPower"
            case batteryPower = "BatteryPower"
            case systemPower = "SystemPower"
            case healthByMaxCapacity = "HealthByMaxCapacity"
            case healthByNominalCapacity = "HealthByNominalCapacity"
            case efficiencyLossW = "EfficiencyLossW"
            case adapterEfficiencyPercent = "AdapterEfficiencyPercent"
            case designEnergyWh = "DesignEnergyWh"
            case maxEnergyWh = "MaxEnergyWh"
            case currentEnergyWh = "CurrentEnergyWh"
            case wearPercent = "WearPercent"
            case cycleUsagePercent = "CycleUsagePercent"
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
    public let dischargeThreshold: Int?
    public let holdDurationMinutes: Int?
    public let restoreLimit: Int?
    public let scheduledAt: String
}

public struct TelemetryState: Codable, Sendable {
    public var smart: SmartStatus? = nil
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
    public let heatProtectionActive: Bool?
    public let autoDischargeActive: Bool?
    public let batteryTemperatureC: Double?
    public let lowPowerMode: LowPowerStatus?
    public let statusMode: BrimStatusMode?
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

public struct HeatProtectionEvent: Codable, Sendable {
    public let active: Bool
    public let temperatureC: Double
    public let thresholdC: Double
    public let ts: Int64
}

public struct ScheduleDaemonEvent: Codable, Sendable {
    public let type: String
    public let ruleId: String
    public let ruleName: String
    public let action: String
    public let error: String?
    public let ts: Int64
}

public struct DaemonEvent: Sendable {
    public enum Payload: Sendable {
        case stateChanged(StateChangedEvent)
        case calibrationPhase(CalibrationPhaseEvent)
        case calibrationAction(CalibrationActionEvent)
        case chargeOnceAction(ChargeOnceActionEvent)
        case heatProtection(HeatProtectionEvent)
        case schedule(ScheduleDaemonEvent)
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
        case "heat_protection.changed": .heatProtection(try decode(HeatProtectionEvent.self, from: data))
        case "schedule.event": .schedule(try decode(ScheduleDaemonEvent.self, from: data))
        default: .unknown
        }
    }

    var updatesTelemetry: Bool {
        switch event {
        case "state.changed", "calibration.phase", "calibration.action", "charge-once.action",
             "heat_protection.changed", "schedule.event": true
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
