import Foundation

public struct PowerProfile: Codable, Sendable, Equatable {
    public var name = ""
    public var enabled = true
    public var displays = -1
    public var displayName = "", adapterName = "", ssid = ""
    public var minWatts = 0, maxWatts = 0, limit = 80, band = 5
    public var sailing = true, batterySaver = false
    public init() {}
}

public struct SmartSettings: Codable, Sendable, Equatable {
    public var profiles: [PowerProfile] = []
    public var days = 30, drift = 5
    public init() {}
}

public struct SmartRequest: Encodable, Sendable {
    struct Context: Encodable, Sendable {
        let screens: [String]
        let ssid: String
    }
    let action: String
    var settings: SmartSettings?
    var deadline: Int?
    var target: Int?
    var context: Context?

    public init(_ action: String, settings: SmartSettings? = nil, date: Date? = nil, target: Int? = nil) {
        self.action = action
        self.settings = settings
        self.deadline = date.map { Int($0.timeIntervalSince1970) }
        self.target = target
    }

    public static func desktop(_ screens: [String], ssid: String) -> Self {
        var request = Self("context")
        request.context = Context(screens: screens, ssid: ssid)
        return request
    }
}

extension Capabilities {
    public var profileLimits: [Int] {
        guard chargingControl else { return [] }
        guard let supportedLimits, !supportedLimits.isEmpty else { return Array(30...100) }
        return supportedLimits.filter { (11...100).contains($0) }
    }

    public func readyTargets(above limit: Int) -> [Int] {
        let limits = profileLimits
        return [85, 90, 95, 100].filter { $0 > limit && limits.contains($0) }
    }
}

public struct ReadyPlan: Codable, Sendable {
    public let deadline, start, target: Int
    public var startDate: Date { Date(timeIntervalSince1970: Double(start)) }
    public var dueDate: Date { Date(timeIntervalSince1970: Double(deadline)) }
}

public struct SmartStatus: Codable, Sendable {
    public let active: String
    public let paused, wiFiMissing, remind, bottleneck, deficit: Bool
    public let input, load: Double
    public let plan: ReadyPlan?
    public let lastFull, days, drift, savedSeconds, heatEvents: Int
    public let profiles: [PowerProfile]?

    public var settings: SmartSettings {
        var result = SmartSettings()
        result.profiles = profiles ?? []
        result.days = days
        result.drift = drift
        return result
    }
}

public struct HealthDay: Codable, Sendable {
    public let day, cycles, capacity, health, highSeconds, savedSeconds, heatEvents: Int
    public let mean, peak: Double
    public var date: Date { Date(timeIntervalSince1970: Double(day)) }
}
