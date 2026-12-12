import Foundation

public struct DaemonInstallStatus: Codable, Equatable, Sendable {
    public let helperInstalled: Bool
    public let plistInstalled: Bool
    public let socketPresent: Bool
    public let bundledHelperPath: String?

    public var isInstalled: Bool { helperInstalled && plistInstalled }

    public init(helperInstalled: Bool, plistInstalled: Bool, socketPresent: Bool, bundledHelperPath: String?) {
        self.helperInstalled = helperInstalled
        self.plistInstalled = plistInstalled
        self.socketPresent = socketPresent
        self.bundledHelperPath = bundledHelperPath
    }
}

public struct ShellCommandOutput: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol ShellCommandRunner: Sendable {
    func run(executable: String, arguments: [String]) async throws -> ShellCommandOutput
}

public struct ProcessCommandRunner: ShellCommandRunner {
    public init() {}

    public func run(executable: String, arguments: [String]) async throws -> ShellCommandOutput {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = stdout
        process.standardError = stderr

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try process.run() })
            }
        }

        // Drain both streams concurrently so a full pipe cannot block the subprocess.
        async let output = Self.read(stdout.fileHandleForReading)
        async let errors = Self.read(stderr.fileHandleForReading)
        let exitCode = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus)
            }
        }
        return try await ShellCommandOutput(exitCode: exitCode, stdout: output, stderr: errors)
    }

    private static func read(_ handle: FileHandle) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    String(decoding: try handle.readToEnd() ?? Data(), as: UTF8.self)
                })
            }
        }
    }
}

public enum DaemonInstallerError: Error, Equatable, Sendable, LocalizedError {
    case missingBundledHelper
    case userCancelled
    case commandFailed(exitCode: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .missingBundledHelper:
            "The Brim daemon helper is missing. Open a packaged copy of Brim.app and try again."
        case .userCancelled:
            "Administrator authorization was canceled."
        case let .commandFailed(exitCode, message):
            "The daemon command failed (exit code \(exitCode)). \(message)"
        }
    }
}

public struct DaemonInstaller: Sendable {
    public static let daemonLabel = "dev.brim.daemon"
    public static let installedHelperPath = "/Library/PrivilegedHelperTools/dev.brim.daemon"
    public static let launchDaemonPlistPath = "/Library/LaunchDaemons/dev.brim.daemon.plist"
    public static let socketPath = "/var/run/brim.sock"
    public static let configPath = "/etc/brim.json"
    public static let logPath = "/tmp/brim.log"

    private let runner: any ShellCommandRunner
    private let bundledHelperPath: String?
    private let installedHelperPath: String
    private let launchDaemonPlistPath: String
    private let socketPath: String

    public init(
        runner: any ShellCommandRunner = ProcessCommandRunner(),
        bundledHelperPath: String? = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/brim-daemon").path,
        installedHelperPath: String = DaemonInstaller.installedHelperPath,
        launchDaemonPlistPath: String = DaemonInstaller.launchDaemonPlistPath,
        socketPath: String = DaemonInstaller.socketPath
    ) {
        self.runner = runner
        self.bundledHelperPath = bundledHelperPath
        self.installedHelperPath = installedHelperPath
        self.launchDaemonPlistPath = launchDaemonPlistPath
        self.socketPath = socketPath
    }

    public static func posixSingleQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func appleScriptStringLiteral(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    public static func installCommand(helperPath: String, allowNonRootAccess: Bool = true) -> String {
        "\(posixSingleQuote(helperPath)) install" + (allowNonRootAccess ? " --allow-non-root-access" : "")
    }

    public static func uninstallCommand(helperPath: String, removeConfig: Bool = false) -> String {
        let command = "\(posixSingleQuote(helperPath)) uninstall"
        guard removeConfig else { return command }
        let files = [configPath, logPath, "/etc/batt.state.json", "/etc/batt.sleep.json", "/etc/schedules.json", socketPath]
        let directories = ["/etc/history", "/Library/Application Support/Brim"]
        return command + " && /bin/rm -f " + files.map(posixSingleQuote).joined(separator: " ")
            + " && /bin/rm -rf " + directories.map(posixSingleQuote).joined(separator: " ")
    }

    public func inspectStatus() -> DaemonInstallStatus {
        let files = FileManager.default
        return DaemonInstallStatus(
            helperInstalled: files.fileExists(atPath: installedHelperPath),
            plistInstalled: files.fileExists(atPath: launchDaemonPlistPath),
            socketPresent: files.fileExists(atPath: socketPath),
            bundledHelperPath: bundledHelperPath.flatMap { isExecutableFile(at: $0) ? $0 : nil }
        )
    }

    @discardableResult
    public func installDaemon(allowNonRootAccess: Bool = true) async throws -> String {
        guard let helper = inspectStatus().bundledHelperPath else {
            throw DaemonInstallerError.missingBundledHelper
        }
        return try await runWithAdministratorPrivileges(
            Self.installCommand(helperPath: helper, allowNonRootAccess: allowNonRootAccess)
        )
    }

    @discardableResult
    public func uninstallDaemon(removeConfig: Bool = false) async throws -> String {
        let helper = isExecutableFile(at: installedHelperPath) ? installedHelperPath : inspectStatus().bundledHelperPath
        guard let helper else { throw DaemonInstallerError.missingBundledHelper }
        let result = try await runWithAdministratorPrivileges(
            Self.uninstallCommand(helperPath: helper, removeConfig: removeConfig)
        )
        if removeConfig, let domain = Bundle.main.bundleIdentifier, domain == "dev.brim.app" {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        return result
    }

    public func detectOptimizedBatteryChargingConflict() -> Bool {
        let domain = "com.apple.smartcharging.topoffprotection"
        let defaults = UserDefaults(suiteName: domain)?.persistentDomain(forName: domain)
        if let enabled = Self.optimizedChargingEnabled(in: defaults) { return enabled }

        // PowerUIAgent can keep these preferences outside the current user's domain.
        for directory in ["/Library/Preferences", "/var/root/Library/Preferences"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(domain).plist")
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
                  let enabled = Self.optimizedChargingEnabled(in: plist as? [String: Any])
            else { continue }
            return enabled
        }
        return false
    }

    private static func optimizedChargingEnabled(in values: [String: Any]?) -> Bool? {
        guard let value = values?["enabled"] as? NSNumber, value == 0 || value == 1 else { return nil }
        return value.boolValue
    }

    private func isExecutableFile(at path: String) -> Bool {
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        return files.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue && files.isExecutableFile(atPath: path)
    }

    private func runWithAdministratorPrivileges(_ command: String) async throws -> String {
        let script = "do shell script \(Self.appleScriptStringLiteral(command)) with administrator privileges"
        let output: ShellCommandOutput
        do {
            output = try await runner.run(executable: "/usr/bin/osascript", arguments: ["-e", script])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DaemonInstallerError.commandFailed(exitCode: -1, message: error.localizedDescription)
        }

        let stdout = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.exitCode != 0 else { return stdout }
        let stderr = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = stderr.isEmpty ? stdout : stderr
        if output.exitCode == -128 || message == "-128" || message.hasSuffix("(-128)") {
            throw DaemonInstallerError.userCancelled
        }
        throw DaemonInstallerError.commandFailed(exitCode: output.exitCode, message: message)
    }
}

public enum ChargingConflict: String, Sendable, CaseIterable {
    case batt = "batt"
    case brew = "Homebrew batt"
    case aldente = "AlDente"
    case batfi = "BatFi"

    public var stopCommand: String {
        switch self {
        case .batt: "sudo launchctl bootout system/cc.chlc.batt && sudo rm -f /Library/LaunchDaemons/cc.chlc.batt.plist"
        case .brew: "sudo brew services stop batt"
        case .aldente: "osascript -e 'quit app \"AlDente\"'"
        case .batfi: "osascript -e 'quit app \"BatFi\"'"
        }
    }

    public static func detect(names: [String]) -> [Self] {
        let labels = Set(names.map { name in
            let file = (name as NSString).lastPathComponent.lowercased()
            return file.hasSuffix(".plist") ? String(file.dropLast(6)) : file
        })
        var found: [Self] = []
        if labels.contains("cc.chlc.batt") || (labels.contains("batt") && !labels.contains("homebrew.mxcl.batt")) {
            found.append(.batt)
        }
        if labels.contains("homebrew.mxcl.batt") { found.append(.brew) }
        if labels.contains("com.davidwernhart.helper") || labels.contains(where: { $0.contains("aldente") }) {
            found.append(.aldente)
        }
        if labels.contains(where: { $0.contains("batfi") }) { found.append(.batfi) }
        return found
    }
}

extension DaemonInstaller {
    public func chargingConflicts() async -> [ChargingConflict] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/Library/LaunchDaemons")) ?? []
        let processes = try? await runner.run(executable: "/bin/ps", arguments: ["-axo", "comm="])
        let names = processes?.stdout.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        return ChargingConflict.detect(names: files + names)
    }
}
