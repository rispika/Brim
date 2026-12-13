import Darwin
import Foundation

public struct DiagnosticsReport: Codable, Sendable {
    public let generatedAt: String
    public let appVersion: String
    public let macOSVersion: String
    public let installStatus: DaemonInstallStatus
    public let telemetry: TelemetrySnapshot?
    public let recentLogTail: [String]
}

public enum DiagnosticsExporter {
    public static func redact(_ text: String, username: String, homeDirectory: String) -> String {
        Redactor(username: username, homeDirectory: homeDirectory).redact(text)
    }

    public static func generate(
        snapshot: TelemetrySnapshot?,
        appVersion: String,
        installStatus: DaemonInstallStatus,
        logPath: String = DaemonInstaller.logPath,
        maxLogLines: Int = 300
    ) -> DiagnosticsReport {
        let redactor = Redactor(username: NSUserName(), homeDirectory: NSHomeDirectory())
        return DiagnosticsReport(
            generatedAt: Date().ISO8601Format(),
            appVersion: appVersion,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            installStatus: DaemonInstallStatus(
                helperInstalled: installStatus.helperInstalled,
                plistInstalled: installStatus.plistInstalled,
                socketPresent: installStatus.socketPresent,
                bundledHelperPath: installStatus.bundledHelperPath.map(redactor.redact)
            ),
            telemetry: snapshot.flatMap(redactor.redactTelemetry),
            recentLogTail: logTail(at: logPath, maxLines: maxLogLines).map(redactor.redact)
        )
    }

    public static func encodeJSON(_ report: DiagnosticsReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(report)
    }

    private static func logTail(at path: String, maxLines: Int) -> [String] {
        guard maxLines > 0 else { return [] }
        // The log is in a shared directory. Avoid following symlinks or reading special files.
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return [] }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }

        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return [] }
        let byteCount = min(info.st_size, 256 * 1024)
        let start = info.st_size - byteCount
        do {
            var startsWithPartialLine = false
            if start > 0 {
                try file.seek(toOffset: UInt64(start - 1))
                startsWithPartialLine = try file.read(upToCount: 1)?.first != 0x0A
            }
            guard let data = try file.read(upToCount: Int(byteCount)) else { return [] }
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)[...]
            if startsWithPartialLine { lines = lines.dropFirst() }
            if lines.last?.isEmpty == true, data.last == 0x0A { lines = lines.dropLast() }
            return lines.suffix(maxLines).map { line in
                String(decoding: line.last == 0x0D ? line.dropLast() : line, as: UTF8.self)
            }
        } catch {
            return []
        }
    }

    private struct Redactor {
        let pattern: NSRegularExpression?

        init(username: String, homeDirectory: String) {
            var alternatives: [String] = []
            if !homeDirectory.isEmpty, homeDirectory != "/" {
                alternatives.append(NSRegularExpression.escapedPattern(for: homeDirectory))
            }
            if !username.isEmpty {
                alternatives.append(NSRegularExpression.escapedPattern(for: username))
            }
            pattern = alternatives.isEmpty ? nil : try? NSRegularExpression(
                pattern: alternatives.joined(separator: "|"), options: .caseInsensitive
            )
        }

        func redact(_ text: String) -> String {
            pattern?.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "<user>"
            ) ?? text
        }

        func redactTelemetry(_ snapshot: TelemetrySnapshot) -> TelemetrySnapshot? {
            // Transform string values across the telemetry schema while preserving its keys and numeric values.
            // Leave telemetry out if it cannot pass through the redaction step.
            guard let encoded = try? JSONEncoder().encode(snapshot),
                  let object = try? JSONSerialization.jsonObject(with: encoded),
                  let sanitized = try? JSONSerialization.data(withJSONObject: redactJSON(object))
            else { return nil }
            return try? JSONDecoder().decode(TelemetrySnapshot.self, from: sanitized)
        }

        private func redactJSON(_ object: Any) -> Any {
            switch object {
            case let string as String: redact(string)
            // Profile conditions can include a home or workplace SSID.
            case let dictionary as [String: Any]: dictionary.filter { $0.key != "smart" }.mapValues(redactJSON)
            case let array as [Any]: array.map(redactJSON)
            default: object
            }
        }
    }
}

/// Keep the public report independent of logs and the full telemetry schema.
/// Only numeric PD data, fixed capability names and system model/version data cross this boundary.
public struct CommunityReport: Encodable, Sendable {
    public let modelIdentifier, model, macOS, kernel, backend: String
    public let capabilities: [String: Bool]
    public let supportedLimits: [Int]?
    public let ratedWatts: Int?
    public let inputVoltage, inputAmperage: Double?
    public let profiles: [PDProfile]
    public let activePDIndex: Int?

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public var markdown: String {
        let rows = capabilities.keys.sorted().map { "| \($0) | \(capabilities[$0] == true ? "Yes" : "No") |" }
        let activeIndex = profiles.firstIndex { $0.active == true }
        var pd = profiles.enumerated().map { index, profile in
            let active = activeIndex.map { $0 == index } ?? (activePDIndex == index + 1)
            return "- \(profile.voltageV) V × \(profile.maxCurrentA) A · \(profile.watts) W" + (active ? " (active)" : "")
        }
        if let ratedWatts { pd.insert("- Rated · \(ratedWatts) W", at: 0) }
        if let inputVoltage, let inputAmperage { pd.insert("- Input · \(inputVoltage) V × \(inputAmperage) A", at: 0) }
        return """
        ## Brim · Hardware compatibility
        - \(model)
        - macOS \(macOS) · Darwin \(kernel)
        - Backend · \(backend)
        - Limits · \(supportedLimits?.map { "\($0)%" }.joined(separator: ", ") ?? "No discrete list reported")

        | Probe | Available |
        | --- | --- |
        \(rows.joined(separator: "\n"))

        ### USB-C PD
        \(pd.isEmpty ? "Unavailable" : pd.joined(separator: "\n"))
        """
    }
}

extension DiagnosticsExporter {
    public static func community(snapshot: TelemetrySnapshot?) -> CommunityReport {
        let adapter = snapshot?.power?.adapter
        let caps = snapshot?.state?.capabilities
        let mode = snapshot?.state?.chargeControlMode ?? .unknown
        let backend = switch mode {
        case .legacy: "Legacy SMC"
        case .firmware: "Firmware"
        case .native: "macOS 27 Native PowerUIAgent"
        case .adapter: "Adapter Mode"
        default: mode.rawValue
        }
        var matrix: [String: Bool] = [:]
        if let caps {
            for key in ["CH0B", "CH0C", "CHTE", "bfF0", "bfD0", "bfE0", "CH0I", "CH0J", "CHIE"] {
                matrix["SMC · " + key] = caps.smcKeys?[key]
            }
            matrix["Charging control"] = caps.chargingControl
            matrix["Independent adapter control"] = caps.adapterControl
            matrix["MagSafe LED"] = caps.magSafeLED
            matrix["Sleep hooks"] = caps.sleepHooks
            matrix["Calibration"] = caps.calibration
            matrix["PowerUIAgent active"] = mode == .native
            if mode == .native { matrix["PowerUIAgent exact targets"] = caps.nativeExactTargets ?? false }
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return CommunityReport(modelIdentifier: MacModelDisplayName.systemString("hw.model") ?? "unknown",
                               model: MacModelDisplayName.current,
                               macOS: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
                               kernel: MacModelDisplayName.systemString("kern.osrelease") ?? "unknown",
                               backend: backend, capabilities: matrix, supportedLimits: caps?.supportedLimits,
                               ratedWatts: adapter?.ratedWatts, inputVoltage: adapter?.inputVoltage,
                               inputAmperage: adapter?.inputAmperage, profiles: adapter?.pdProfiles ?? [],
                               activePDIndex: adapter?.activePDIndex)
    }
}
