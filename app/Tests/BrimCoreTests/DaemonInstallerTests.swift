@testable import BrimCore
import Foundation
import Testing

struct DaemonInstallerTests {
    @Test
    func quotesPathForPOSIXShell() {
        let path = #"/Applications/Brim's "Beta" $(printf hi) `date` \ daemon"#
        let expected = #"'/Applications/Brim'\''s "Beta" $(printf hi) `date` \ daemon'"#
        #expect(DaemonInstaller.posixSingleQuote(path) == expected)
        #expect(DaemonInstaller.posixSingleQuote("") == "''")
        #expect(DaemonInstaller.installCommand(helperPath: path) == expected + " install --allow-non-root-access")
        #expect(DaemonInstaller.installCommand(helperPath: path, allowNonRootAccess: false) == expected + " install")
        #expect(DaemonInstaller.uninstallCommand(helperPath: path) == expected + " uninstall")
        #expect(DaemonInstaller.uninstallCommand(helperPath: path, removeConfig: true) ==
                expected + " uninstall && /bin/rm -f '/etc/brim.json' '/tmp/brim.log' '/etc/batt.state.json' '/etc/batt.sleep.json' '/etc/schedules.json' '/var/run/brim.sock' && /bin/rm -rf '/etc/history' '/Library/Application Support/Brim'")
    }

    @Test
    func escapesAppleScriptStringLiteral() {
        let path = #"/Applications/Brim's "Beta" $(printf hi) `date` \ daemon"#
        let expected = #""/Applications/Brim's \"Beta\" $(printf hi) `date` \\ daemon""#
        #expect(DaemonInstaller.appleScriptStringLiteral(path) == expected)
        #expect(DaemonInstaller.appleScriptStringLiteral("a\rb\nc\td") == #""a\rb\nc\td""#)
    }

    @Test
    func shellAndAppleScriptPreserveMetacharacters() async throws {
        let value = #"/Applications/Brim's "Beta" $(printf hi) `date` \ daemon"#
        let command = "printf '%s' \(DaemonInstaller.posixSingleQuote(value))"
        let script = "do shell script \(DaemonInstaller.appleScriptStringLiteral(command)) without altering line endings"
        let output = try await ProcessCommandRunner().run(executable: "/usr/bin/osascript", arguments: ["-e", script])
        #expect(output == ShellCommandOutput(exitCode: 0, stdout: value + "\n", stderr: ""))
    }

    @Test
    func processRunnerDrainsBothPipes() async throws {
        let output = try await ProcessCommandRunner().run(
            executable: "/bin/sh",
            arguments: ["-c", "/usr/bin/head -c 131072 /dev/zero; /usr/bin/head -c 131072 /dev/zero >&2; exit 7"]
        )
        #expect(output.exitCode == 7)
        #expect(output.stdout.utf8.count == 131_072)
        #expect(output.stderr.utf8.count == 131_072)
    }

    @Test
    func inspectsStatusUsingInjectedPaths() throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let installer = fixture.installer()
        #expect(installer.inspectStatus() == DaemonInstallStatus(
            helperInstalled: false, plistInstalled: false, socketPresent: false, bundledHelperPath: nil
        ))
        try fixture.writeExecutable(at: fixture.bundle)
        try fixture.writeExecutable(at: fixture.helper)
        try Data().write(to: fixture.plist)
        #expect(installer.inspectStatus().isInstalled)
        #expect(!installer.inspectStatus().socketPresent)

        try Data().write(to: fixture.socket)
        #expect(installer.inspectStatus() == DaemonInstallStatus(
            helperInstalled: true, plistInstalled: true, socketPresent: true, bundledHelperPath: fixture.bundle.path
        ))
        try FileManager.default.removeItem(at: fixture.plist)
        #expect(!installer.inspectStatus().isInstalled)
    }

    @Test
    func installsUsingPackagedHelperAndAdministratorPrivileges() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try fixture.writeExecutable(at: fixture.bundle)
        let runner = MockRunner(output: .init(exitCode: 0, stdout: "Installed\n", stderr: ""))
        #expect(try await fixture.installer(runner: runner).installDaemon() == "Installed")
        let call = try #require(await runner.calls.first)
        #expect(call.executable == "/usr/bin/osascript")
        #expect(call.arguments == ["-e", administratorScript(DaemonInstaller.installCommand(helperPath: fixture.bundle.path))])
    }

    @Test
    func uninstallsUsingInstalledHelperEvenWithoutBundle() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try fixture.writeExecutable(at: fixture.helper)
        let runner = MockRunner(output: .init(exitCode: 0, stdout: "Uninstalled\n", stderr: ""))
        #expect(try await fixture.installer(runner: runner).uninstallDaemon(removeConfig: true) == "Uninstalled")
        let call = try #require(await runner.calls.first)
        #expect(call.executable == "/usr/bin/osascript")
        #expect(call.arguments == [
            "-e", administratorScript(DaemonInstaller.uninstallCommand(helperPath: fixture.helper.path, removeConfig: true)),
        ])
    }

    @Test
    func uninstallFallsBackToBundleForPartialInstall() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try fixture.writeExecutable(at: fixture.bundle)
        let runner = MockRunner(output: .init(exitCode: 0, stdout: "", stderr: ""))
        try await fixture.installer(runner: runner).uninstallDaemon()
        #expect(await runner.calls.first?.arguments == [
            "-e", administratorScript(DaemonInstaller.uninstallCommand(helperPath: fixture.bundle.path)),
        ])
    }

    @Test(arguments: [true, false])
    func mapsAuthorizationCancellationForBothCommands(install: Bool) async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try fixture.writeExecutable(at: fixture.bundle)
        let runner = MockRunner(output: .init(exitCode: 1, stdout: "", stderr: "0:18: execution error: User canceled. (-128)\n"))
        let installer = fixture.installer(runner: runner)
        await #expect(throws: DaemonInstallerError.userCancelled) {
            if install { try await installer.installDaemon() }
            else { try await installer.uninstallDaemon() }
        }
    }

    @Test(arguments: [true, false])
    func surfacesCommandFailureForBothCommands(install: Bool) async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        try fixture.writeExecutable(at: fixture.bundle)
        let runner = MockRunner(output: .init(exitCode: 5, stdout: "progress", stderr: "launchctl failed\n"))
        let installer = fixture.installer(runner: runner)
        await #expect(throws: DaemonInstallerError.commandFailed(exitCode: 5, message: "launchctl failed")) {
            if install { try await installer.installDaemon() }
            else { try await installer.uninstallDaemon() }
        }
    }

    @Test
    func missingHelperDoesNotInvokeRunner() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let runner = MockRunner(output: .init(exitCode: 0, stdout: "", stderr: ""))
        let installer = fixture.installer(runner: runner)
        await #expect(throws: DaemonInstallerError.missingBundledHelper) { try await installer.installDaemon() }
        await #expect(throws: DaemonInstallerError.missingBundledHelper) { try await installer.uninstallDaemon() }
        #expect(await runner.calls.isEmpty)
    }

    private func administratorScript(_ command: String) -> String {
        "do shell script \(DaemonInstaller.appleScriptStringLiteral(command)) with administrator privileges"
    }
}

struct DiagnosticsExporterTests {
    @Test
    func redactsHomeAndUsernameInOnePass() {
        let text = #"home /Users/us.er+/Brim.log; user US.ER+; unchanged usXer+"#
        #expect(DiagnosticsExporter.redact(text, username: "us.er+", homeDirectory: "/Users/us.er+") ==
                "home <user>/Brim.log; user <user>; unchanged usXer+")
        #expect(DiagnosticsExporter.redact("/Users/user user", username: "user", homeDirectory: "/Users/user") ==
                "<user> <user>")
        #expect(DiagnosticsExporter.redact("unchanged", username: "", homeDirectory: "") == "unchanged")
    }

    @Test
    func generatesCappedAndRedactedReportThatRoundTripsThroughJSON() throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let home = NSHomeDirectory()
        let username = NSUserName()
        let lines = (1...500).map { "log line \($0) path \(home)/brim.log username \(username)" }
        let log = fixture.directory.appendingPathComponent("brim.log")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: log)
        let status = DaemonInstallStatus(
            helperInstalled: true, plistInstalled: true, socketPresent: false, bundledHelperPath: home + "/Brim.app"
        )
        let snapshot = TelemetrySnapshot(power: nil, calibration: CalibrationStatus(
            phase: "holding", chargePercent: 77, pluggedIn: true, remainingHoldSeconds: 30, startedAt: "",
            paused: false, canPause: true, canCancel: true, message: "launched by \(username)", targetPercent: 80,
            dischargeThreshold: nil, holdDurationMinutes: nil, restoreLimit: nil, scheduledAt: ""
        ), state: nil)

        let report = DiagnosticsExporter.generate(snapshot: snapshot, appVersion: "1.2.3", installStatus: status, logPath: log.path)
        #expect(report.recentLogTail.count == 300)
        #expect(report.recentLogTail.first == "log line 201 path <user>/brim.log username <user>")
        #expect(report.recentLogTail.last == "log line 500 path <user>/brim.log username <user>")
        #expect(report.telemetry?.calibration?.message == "launched by <user>")
        #expect(report.telemetry?.calibration?.chargePercent == 77)
        #expect(report.installStatus.bundledHelperPath == "<user>/Brim.app")

        let data = try DiagnosticsExporter.encodeJSON(report)
        let json = String(decoding: data, as: UTF8.self)
        let decoded = try JSONDecoder().decode(DiagnosticsReport.self, from: data)
        #expect(json.hasPrefix("{\n  \"appVersion\""))
        #expect(decoded.generatedAt.hasSuffix("Z"))
        #expect(ISO8601DateFormatter().date(from: decoded.generatedAt) != nil)
        #expect(decoded.generatedAt == report.generatedAt)
        #expect(decoded.appVersion == "1.2.3")
        #expect(decoded.macOSVersion == report.macOSVersion)
        #expect(decoded.installStatus == report.installStatus)
        #expect(decoded.telemetry?.calibration?.message == report.telemetry?.calibration?.message)
        #expect(decoded.recentLogTail == report.recentLogTail)
    }

    @Test
    func handlesMissingLogsAndSkipsSymbolicLinks() throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let status = fixture.installer().inspectStatus()
        let log = fixture.directory.appendingPathComponent("brim.log")
        let target = fixture.directory.appendingPathComponent("unrelated.log")
        try Data("Unrelated file\n".utf8).write(to: target)

        #expect(DiagnosticsExporter.generate(snapshot: nil, appVersion: "1", installStatus: status, logPath: log.path)
            .recentLogTail.isEmpty)
        try FileManager.default.createSymbolicLink(at: log, withDestinationURL: target)
        #expect(DiagnosticsExporter.generate(snapshot: nil, appVersion: "1", installStatus: status, logPath: log.path)
            .recentLogTail.isEmpty)
    }
}

private actor MockRunner: ShellCommandRunner {
    struct Call {
        let executable: String
        let arguments: [String]
    }

    let output: ShellCommandOutput
    private(set) var calls: [Call] = []

    init(output: ShellCommandOutput) {
        self.output = output
    }

    func run(executable: String, arguments: [String]) async -> ShellCommandOutput {
        calls.append(Call(executable: executable, arguments: arguments))
        return output
    }
}

private struct DaemonFixture {
    let directory: URL
    var bundle: URL { directory.appendingPathComponent("Brim's Beta `test` $(test)/brim-daemon") }
    var helper: URL { directory.appendingPathComponent("dev.brim.daemon") }
    var plist: URL { directory.appendingPathComponent("dev.brim.daemon.plist") }
    var socket: URL { directory.appendingPathComponent("brim.sock") }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func installer(runner: any ShellCommandRunner = ProcessCommandRunner()) -> DaemonInstaller {
        DaemonInstaller(runner: runner, bundledHelperPath: bundle.path, installedHelperPath: helper.path,
                        launchDaemonPlistPath: plist.path, socketPath: socket.path)
    }

    func writeExecutable(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}
