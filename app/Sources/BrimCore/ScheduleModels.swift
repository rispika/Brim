import Foundation

public enum ScheduleActionType: String, Codable, Sendable, CaseIterable {
    case setLimit = "set_limit"
    case topUp = "top_up"
    case discharge = "discharge"
    case restoreLimit = "restore_limit"
    case calibrate = "calibrate"
    case lowPowerMode = "low_power_mode"
    case unknown

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = Self(rawValue: try container.decode(String.self)) ?? .unknown
    }
}

public struct ScheduleRule: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let enabled: Bool
    public let cron: String
    public let action: ScheduleActionType
    public let targetLimit: Int?
    public let durationMinutes: Int?
    public let lowPowerEnabled: Bool?
    public let lastRunAt: String?
    public let lastError: String?
    public let nextRunAt: String?

    public init(id: String = "", name: String, enabled: Bool = true, cron: String,
                action: ScheduleActionType, targetLimit: Int? = nil, durationMinutes: Int? = nil,
                lowPowerEnabled: Bool? = nil, lastRunAt: String? = nil, lastError: String? = nil,
                nextRunAt: String? = nil) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.cron = cron
        self.action = action
        self.targetLimit = targetLimit
        self.durationMinutes = durationMinutes
        self.lowPowerEnabled = lowPowerEnabled
        self.lastRunAt = lastRunAt
        self.lastError = lastError
        self.nextRunAt = nextRunAt
    }
}
