import Foundation

public enum HistoryRange: String, Codable, Sendable, CaseIterable {
    case oneHour = "1h"
    case sixHours = "6h"
    case twentyFourHours = "24h"
    case sevenDays = "7d"
    case thirtyDays = "30d"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self(rawValue: raw) ?? .twentyFourHours
    }
}

public struct HistorySample: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64 { ts }

    public let ts: Int64
    public let charge: Int
    public let rawCharge: Double?
    public let temperatureC: Double?
    public let acPower: Double
    public let batteryPower: Double
    public let systemPower: Double
    public let health: Int?
    public let cycleCount: Int?
    public let upperLimit: Int?
    public let state: String?

    public init(ts: Int64, charge: Int, rawCharge: Double? = nil, temperatureC: Double? = nil,
                acPower: Double = 0, batteryPower: Double = 0, systemPower: Double = 0,
                health: Int? = nil, cycleCount: Int? = nil, upperLimit: Int? = nil, state: String? = nil) {
        self.ts = ts
        self.charge = charge
        self.rawCharge = rawCharge
        self.temperatureC = temperatureC
        self.acPower = acPower
        self.batteryPower = batteryPower
        self.systemPower = systemPower
        self.health = health
        self.cycleCount = cycleCount
        self.upperLimit = upperLimit
        self.state = state
    }
}

public struct HistorySummary: Codable, Sendable, Equatable {
    public let count: Int
    public let minCharge: Int
    public let maxCharge: Int
    public let avgTempC: Double?
    public let maxTempC: Double?
    public let avgSystemPower: Double
    public let maxACPower: Double
    public let latestHealth: Int?
    public let latestCycles: Int?

    public init(count: Int, minCharge: Int, maxCharge: Int, avgTempC: Double? = nil,
                maxTempC: Double? = nil, avgSystemPower: Double = 0, maxACPower: Double = 0,
                latestHealth: Int? = nil, latestCycles: Int? = nil) {
        self.count = count
        self.minCharge = minCharge
        self.maxCharge = maxCharge
        self.avgTempC = avgTempC
        self.maxTempC = maxTempC
        self.avgSystemPower = avgSystemPower
        self.maxACPower = maxACPower
        self.latestHealth = latestHealth
        self.latestCycles = latestCycles
    }
}

public struct HistoryQueryResult: Codable, Sendable, Equatable {
    public let range: String
    public let from: Int64
    public let to: Int64
    public let samples: [HistorySample]
    public let summary: HistorySummary

    public init(range: String, from: Int64, to: Int64, samples: [HistorySample] = [],
                summary: HistorySummary) {
        self.range = range
        self.from = from
        self.to = to
        self.samples = samples
        self.summary = summary
    }
}
