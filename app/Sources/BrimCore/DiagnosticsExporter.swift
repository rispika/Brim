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
