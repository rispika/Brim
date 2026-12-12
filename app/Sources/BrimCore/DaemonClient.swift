import Foundation

public struct DaemonClient: Sendable {
    public static let defaultSocketPath = "/var/run/brim.sock"
    public let socketPath: String
    private let socket: UnixSocketClient

    public init(socketPath: String? = nil) {
        let environmentPath = ProcessInfo.processInfo.environment["BRIM_SOCKET_PATH"]
        let resolvedPath = socketPath ?? environmentPath.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultSocketPath
        self.socketPath = resolvedPath
        socket = UnixSocketClient(path: resolvedPath)
    }

    public func smart(_ request: SmartRequest) async throws -> String {
        try await mutate(method: "PUT", resource: "/smart", body: encode(request))
    }

    public func archive() async throws -> [HealthDay] {
        let data = try await socket.request(method: "GET", resource: "/archive", body: nil)
        return try decode([HealthDay].self, from: data)
    }

    public func systemChargeLimit() async throws -> Int {
        let data = try await socket.request(method: "GET", resource: "/system-charge-limit", body: nil)
        return try decode(Int.self, from: data)
    }

    public func fetchTelemetry() async throws -> TelemetrySnapshot {
        let data = try await socket.request(method: "GET", resource: "/telemetry", body: nil)
        return try decode(TelemetrySnapshot.self, from: data)
    }

    public func setLimit(_ limit: Int) async throws -> String {
        try await mutate(method: "PUT", resource: "/limit", body: encode(limit))
    }

    public func setLowerLimitDelta(_ delta: Int) async throws -> String {
        try await mutate(method: "PUT", resource: "/lower-limit-delta", body: encode(delta))
    }

    public func chargeOnceToFull() async throws -> String {
        try await mutate(method: "POST", resource: "/charge-once/full")
    }

    public func chargeOnceToLimit() async throws -> String {
        try await mutate(method: "POST", resource: "/charge-once/limit")
    }

    public func chargeOnce(target: Int) async throws -> String {
        try await mutate(method: "POST", resource: "/charge-once/target", body: encode(["target": target]))
    }

    public func cancelChargeOnce() async throws -> String {
        try await mutate(method: "POST", resource: "/charge-once/cancel")
    }

    public func disableFor(duration: String) async throws -> String {
        try await mutate(method: "PUT", resource: "/disable", body: encode(duration))
    }

    public func disableAdapterFor(duration: String) async throws -> String {
        try await mutate(method: "PUT", resource: "/adapter/disable", body: encode(duration))
    }

    public func setAdapter(enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/adapter", body: encode(enabled))
    }

    public func setHeatProtection(enabled: Bool, thresholdC: Double? = nil,
                                  hysteresisC: Double? = nil) async throws -> String {
        let body = HeatProtectionRequest(enabled: enabled, thresholdC: thresholdC, hysteresisC: hysteresisC)
        return try await mutate(method: "PUT", resource: "/heat-protection", body: encode(body))
    }

    public func setAutoDischarge(enabled: Bool, minBattery: Int? = nil) async throws -> String {
        let body = AutoDischargeRequest(enabled: enabled, minBattery: minBattery)
        return try await mutate(method: "PUT", resource: "/auto-discharge", body: encode(body))
    }

    public func setMagSafeLED(mode: String) async throws -> String {
        try await mutate(method: "PUT", resource: "/magsafe-led", body: encode(mode))
    }

    public func setMagSafeLEDSleepOff(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/magsafe-led/sleep-off", body: encode(enabled))
    }

    public func setPreventIdleSleep(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/prevent-idle-sleep", body: encode(enabled))
    }

    public func setDisableChargingPreSleep(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/disable-charging-pre-sleep", body: encode(enabled))
    }

    public func setPreventSystemSleep(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/prevent-system-sleep", body: encode(enabled))
    }

    public func setAllowDisplaySleep(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/allow-display-sleep", body: encode(enabled))
    }

    public func setPreventSleepOnAdapterDisable(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/prevent-sleep-on-adapter-disable", body: encode(enabled))
    }

    public func setAdapterMode(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/adapter-mode", body: encode(enabled))
    }

    public func setNoDrain(_ enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/no-drain", body: encode(enabled))
    }

    public func fetchLowPowerMode() async throws -> LowPowerStatus {
        let data = try await socket.request(method: "GET", resource: "/low-power-mode", body: nil)
        return try decode(LowPowerStatus.self, from: data)
    }

    public func setLowPowerMode(scope: String = "all", enabled: Bool) async throws -> String {
        let body = LowPowerModeRequest(scope: scope, enabled: enabled)
        return try await mutate(method: "PUT", resource: "/low-power-mode", body: encode(body))
    }

    public func setPowerMode(scope: String = "all", mode: PowerMode) async throws -> String {
        let body = PowerModeRequest(scope: scope, mode: mode)
        return try await mutate(method: "PUT", resource: "/low-power-mode", body: encode(body))
    }

    public func setLowPowerModeAuto(onDischarge: Bool? = nil, onBattery: Bool? = nil, belowPercent: Int? = nil) async throws -> String {
        let body = LowPowerAutoRequest(onDischarge: onDischarge, onBattery: onBattery, belowPercent: belowPercent)
        return try await mutate(method: "PUT", resource: "/low-power-mode/auto", body: encode(body))
    }

    public enum CalibrationSchedule: Sendable {
        case set(String), postponeHour, skip
    }

    public func changeCalibrationSchedule(_ action: CalibrationSchedule) async throws -> String {
        switch action {
        case .set(let cron): try await mutate(method: "PUT", resource: "/schedule", body: encode(cron))
        case .postponeHour: try await mutate(method: "PUT", resource: "/schedule/postpone", body: encode("1h"))
        case .skip: try await mutate(method: "PUT", resource: "/schedule/skip")
        }
    }

    public func startCalibration() async throws -> String {
        try await mutate(method: "POST", resource: "/calibration/start")
    }

    public func pauseCalibration() async throws -> String {
        try await mutate(method: "POST", resource: "/calibration/pause")
    }

    public func resumeCalibration() async throws -> String {
        try await mutate(method: "POST", resource: "/calibration/resume")
    }

    public func cancelCalibration() async throws -> String {
        try await mutate(method: "POST", resource: "/calibration/cancel")
    }

    public func setCalibrationDischargeThreshold(_ threshold: Int) async throws -> String {
        try await mutate(method: "PUT", resource: "/calibration/discharge-threshold", body: encode(threshold))
    }

    public func setCalibrationHoldDuration(_ minutes: Int) async throws -> String {
        try await mutate(method: "PUT", resource: "/calibration/hold-duration", body: encode(minutes))
    }

    public func fetchHistory(range: HistoryRange = .twentyFourHours,
                             maxPoints: Int = 360) async throws -> HistoryQueryResult {
        var components = URLComponents()
        components.path = "/history"
        components.queryItems = [
            URLQueryItem(name: "range", value: range.rawValue),
            URLQueryItem(name: "maxPoints", value: String(maxPoints)),
        ]
        guard let resource = components.string else {
            throw transportError("Could not build the history query path.")
        }
        let data = try await socket.request(method: "GET", resource: resource, body: nil)
        return try decode(HistoryQueryResult.self, from: data)
    }

    public func fetchRecentEvents(limit: Int = 50) async throws -> [ActivityEvent] {
        let data = try await socket.request(method: "GET", resource: "/events/recent?limit=\(limit)", body: nil)
        return try decode([ActivityEvent].self, from: data)
    }

    public func fetchSchedules() async throws -> [ScheduleRule] {
        let data = try await socket.request(method: "GET", resource: "/schedules", body: nil)
        return try decode([ScheduleRule].self, from: data)
    }

    public func upsertSchedule(_ rule: ScheduleRule) async throws -> ScheduleRule {
        let method = rule.id.isEmpty ? "POST" : "PUT"
        let resource = rule.id.isEmpty ? "/schedules" : "/schedules/\(rule.id)"
        let data = try await socket.request(method: method, resource: resource, body: encode(rule))
        return try decode(ScheduleRule.self, from: data)
    }

    public func deleteSchedule(id: String) async throws -> String {
        try await mutate(method: "DELETE", resource: "/schedules/\(id)")
    }

    public func setScheduleEnabled(id: String, enabled: Bool) async throws -> ScheduleRule {
        let data = try await socket.request(method: "PUT", resource: "/schedules/\(id)/enabled",
                                           body: encode(enabled))
        return try decode(ScheduleRule.self, from: data)
    }

    public func eventStream() -> AsyncThrowingStream<DaemonEvent, Error> {
        socket.stream(resource: "/event") { response, emit in
            try parseEvents(response) { update in
                if case .event(let event) = update { try emit(event) }
            }
        }.events
    }

    func eventUpdates() -> SocketStream<EventUpdate> {
        socket.stream(resource: "/event") { response, emit in
            try emit(.opened)
            try parseEvents(response, emit: emit)
        }
    }

    private func mutate(method: String, resource: String, body: Data? = nil) async throws -> String {
        let data = try await socket.request(method: method, resource: resource, body: body)
        if data.isEmpty { return "" }
        if let text = try? JSONDecoder().decode(String.self, from: data) {
            return text
        }
        if let ack = try? JSONDecoder().decode(MutationAckResponse.self, from: data),
           ack.ok != nil || ack.message != nil {
            if ack.ok == false {
                throw DaemonConnectionError.httpError(
                    statusCode: 200,
                    message: ack.message ?? "Daemon reported an unsuccessful mutation."
                )
            }
            return ack.message ?? "ok"
        }
        return try decode(String.self, from: data)
    }
}

private struct MutationAckResponse: Decodable {
    let ok: Bool?
    let message: String?
}

private func encode<Value: Encodable>(_ value: Value) throws -> Data {
    try JSONEncoder().encode(value)
}

private struct HeatProtectionRequest: Encodable {
    let enabled: Bool
    let thresholdC: Double?
    let hysteresisC: Double?
}

private struct AutoDischargeRequest: Encodable {
    let enabled: Bool
    let minBattery: Int?
}

private struct LowPowerModeRequest: Encodable {
    let scope: String
    let enabled: Bool
}

private struct PowerModeRequest: Encodable {
    let scope: String
    let mode: PowerMode
}

private struct LowPowerAutoRequest: Encodable {
    let onDischarge: Bool?
    let onBattery: Bool?
    let belowPercent: Int?
}

enum EventUpdate: Sendable {
    case opened
    case retry(Duration)
    case event(DaemonEvent)
}

private func parseEvents(_ response: HTTPResponse, emit: (EventUpdate) throws -> Void) throws {
    var parser = EventParser()
    while let bytes = try response.nextBytes() {
        try parser.append(bytes, emit: emit)
    }
}

private struct EventParser {
    private let maximumSize = 256 * 1024
    private var line = Data()
    private var data = Data()
    private var name = ""
    private var skipLF = false
    private var firstLine = true

    mutating func append(_ bytes: Data, emit: (EventUpdate) throws -> Void) throws {
        for byte in bytes {
            if skipLF {
                skipLF = false
                if byte == 10 { continue }
            }
            if byte == 10 || byte == 13 {
                skipLF = byte == 13
                try parseLine(emit: emit)
                line.removeAll(keepingCapacity: true)
            } else {
                guard line.count < maximumSize else { throw transportError("An event stream line is too large.") }
                line.append(byte)
            }
        }
    }

    private mutating func parseLine(emit: (EventUpdate) throws -> Void) throws {
        var bytes = line[...]
        if firstLine {
            firstLine = false
            if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes = bytes.dropFirst(3) }
        }
        if bytes.isEmpty {
            if !data.isEmpty {
                try emit(.event(DaemonEvent(event: name.isEmpty ? "message" : name, data: data.dropLast())))
                data = Data()
            }
            name = ""
            return
        }

        let colon = bytes.firstIndex(of: 58) ?? bytes.endIndex
        var value = bytes[colon...]
        if !value.isEmpty { value = value.dropFirst() }
        if value.first == 32 { value = value.dropFirst() }
        switch String(decoding: bytes[..<colon], as: UTF8.self) {
        case "event":
            name = String(decoding: value, as: UTF8.self)
        case "data":
            guard data.count + value.count < maximumSize else {
                throw transportError("An event stream frame is too large.")
            }
            data.append(contentsOf: value)
            data.append(10)
        case "retry":
            if !value.isEmpty, value.allSatisfy({ (48...57).contains($0) }),
               let milliseconds = Int64(String(decoding: value, as: UTF8.self)) {
                try emit(.retry(.milliseconds(milliseconds)))
            }
        default:
            break
        }
    }
}

public struct BundlePreview: Decodable, Sendable {
    public var changed: [String]
    public let temporaryActionConflict: Bool?
    public let notifications: NotificationPreferences
}

extension DaemonClient {
    public func exportSettings(notifications: NotificationPreferences) async throws -> Data {
        let data = try await socket.request(method: "GET", resource: "/config/bundle", body: nil)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        object["notifications"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(notifications))
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public func importSettings(_ data: Data, dryRun: Bool, current: NotificationPreferences) async throws -> BundlePreview {
        let response = try await socket.request(method: "PUT", resource: "/config/bundle?dryRun=\(dryRun)", body: data)
        var result = try JSONDecoder().decode(BundlePreview.self, from: response)
        if result.notifications != current { result.changed.append("notifications") }
        return result
    }
}
