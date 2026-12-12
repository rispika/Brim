import AppKit
import BrimCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct DiagnosticsSettingsView: View {
    private enum DaemonAction {
        case install, uninstall
    }

    private let store: BrimStore
    private let preferences: AppPreferences
    private let onOpenOnboarding: () -> Void
    private let installer = DaemonInstaller()

    @State private var installStatus: DaemonInstallStatus
    @State private var daemonAction: DaemonAction?
    @State private var serviceNotice: (message: String, isError: Bool)?
    @State private var uninstallNotice: (message: String, isError: Bool)?
    @State private var exportNotice: (message: String, isError: Bool)?
    @State private var isExporting = false
    @State private var confirmsUninstall = false
    @State private var removeConfig = false

    init(store: BrimStore, preferences: AppPreferences, onOpenOnboarding: @escaping () -> Void) {
        self.store = store
        self.preferences = preferences
        self.onOpenOnboarding = onOpenOnboarding
        _installStatus = State(initialValue: installer.inspectStatus())
    }

    private var strings: BrimL10n { preferences.strings }
    private var canUninstall: Bool {
        installStatus.helperInstalled || installStatus.plistInstalled
            || installStatus.socketPresent || store.connection == .connected
    }

    var body: some View {
        Form {
            DaemonVersionBanner(store: store, strings: strings)
            serviceCard
            Section(strings.t("Charging conflicts", "充电冲突")) {
                ChargingConflictView(store: store, strings: strings)
            }
            exportCard
            CommunitySection(store: store, strings: strings)
            uninstallCard
        }
        .formStyle(.grouped)
        .focusEffectDisabled()
        .onAppear { refreshStatus() }
        .onChange(of: store.connection) { _, _ in refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatus()
        }
        .sheet(isPresented: $confirmsUninstall) { uninstallConfirmation }
    }

    private var serviceCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 11) {
                DaemonServiceStatusRows(status: installStatus, strings: strings)


                LabeledContent(strings.t("Daemon version", "守护进程版本"),
                               value: store.snapshot?.state?.version ?? "—")
                LabeledContent(strings.t("Charge control backend", "充电控制后端"), value: backendLabel)
                HStack {
                    Button(strings.t("Install / Reinstall Daemon", "安装或重新安装守护进程")) {
                        runDaemonAction(.install)
                    }
                    .disabled(daemonAction != nil || installStatus.bundledHelperPath == nil)
                    Button(strings.t("Open Setup Wizard", "打开设置向导"), action: onOpenOnboarding)
                        .disabled(daemonAction != nil)
                    if daemonAction == .install {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(strings.t("Installing daemon", "正在安装守护进程"))
                    }
                }
                .controlSize(.regular)
                if installStatus.bundledHelperPath == nil {
                    Text(strings.t("Open a packaged copy of Brim.app to install the helper.",
                                   "请打开已打包的 Brim.app 以安装助手。"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let serviceNotice { feedback(serviceNotice) }
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Label(strings.t("Daemon Service", "守护进程服务"), systemImage: "gearshape")
                Spacer()
                store.connection.daemonBadge(strings: strings)
            }
        }
    }

    private var exportCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(strings.t(
                    "The report includes the daemon’s status, current battery telemetry, and recent logs. Brim replaces your local username and home folder path with <user>.",
                    "报告包含守护进程状态、当前电池遥测数据和最近的日志。Brim 会将本机用户名和个人文件夹路径替换为 <user>。"
                ))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(strings.t("Export Diagnostics Report…", "导出诊断报告…"), action: exportReport)
                        .disabled(isExporting)
                    if isExporting {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(strings.t("Exporting diagnostics", "正在导出诊断报告"))
                    }
                }
                .controlSize(.regular)
                if let exportNotice { feedback(exportNotice) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        } header: {
            Label(strings.t("Diagnostics Export", "导出诊断"), systemImage: "doc.text")
        }
    }

    private var uninstallCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(uninstallDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(trashInstructions)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(role: .destructive) {
                        removeConfig = false
                        confirmsUninstall = true
                    } label: {
                        Text(strings.t("Uninstall Daemon…", "卸载守护进程…"))
                    }
                    .disabled(daemonAction != nil || !canUninstall)
                    if daemonAction == .uninstall {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(strings.t("Uninstalling daemon", "正在卸载守护进程"))
                    }
                }
                .controlSize(.regular)
                if let uninstallNotice { feedback(uninstallNotice) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        } header: {
            Label(strings.t("Safe Uninstall", "安全卸载"), systemImage: "trash")
                .foregroundStyle(Color.red)
        }
    }

    private var uninstallConfirmation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(strings.t("Uninstall the Brim daemon?", "要卸载 Brim 守护进程吗？"))
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(uninstallDescription)
            Toggle(strings.t("Also delete settings, history, schedules and logs", "同时删除配置、历史记录、调度和日志"),
                   isOn: $removeConfig)
            Text(trashInstructions)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(strings.actions.cancel) { confirmsUninstall = false }
                    .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    let shouldRemoveConfig = removeConfig
                    confirmsUninstall = false
                    runDaemonAction(.uninstall, removeConfig: shouldRemoveConfig)
                } label: {
                    Text(strings.t("Uninstall Daemon", "卸载守护进程"))
                }
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private var uninstallDescription: String {
        strings.t(
            "Uninstalling stops dev.brim.daemon and restores system defaults for charging, adapter power, sleep settings, and MagSafe LED control.",
            "卸载会停止 dev.brim.daemon，并恢复充电、适配器供电、睡眠设置和 MagSafe 指示灯控制的系统默认行为。"
        )
    }

    private var trashInstructions: String {
        strings.t("After uninstalling the daemon, quit Brim and move Brim.app to the Trash in Finder.",
                  "卸载守护进程后，请退出 Brim，并在访达中将 Brim.app 移到废纸篓。")
    }

    private var backendLabel: String {
        store.snapshot?.state?.chargeControlMode.daemonLabel(strings: strings) ?? "—"
    }

    private func refreshStatus() {
        installStatus = installer.inspectStatus()
    }

    private func feedback(_ notice: (message: String, isError: Bool)) -> some View {
        Text(notice.message)
            .font(.callout)
            .foregroundStyle(notice.isError ? Color.red : Color.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func runDaemonAction(_ action: DaemonAction, removeConfig: Bool = false) {
        guard daemonAction == nil else { return }
        daemonAction = action
        serviceNotice = nil
        uninstallNotice = nil
        Task {
            defer {
                refreshStatus()
                daemonAction = nil
            }
            do {
                switch action {
                case .install:
                    try await installer.installDaemon(allowNonRootAccess: true)
                    serviceNotice = (strings.t("Daemon installed.", "守护进程已安装。"), false)
                case .uninstall:
                    try await installer.uninstallDaemon(removeConfig: removeConfig)
                    uninstallNotice = (strings.t("Daemon uninstalled.", "守护进程已卸载。"), false)
                }
                store.retry()
            } catch {
                let notice = strings.daemonFeedback(for: error)
                switch action {
                case .install: serviceNotice = notice
                case .uninstall: uninstallNotice = notice
                }
            }
        }
    }

    private func exportReport() {
        exportNotice = nil
        isExporting = true
        Task {
            defer { isExporting = false }
            guard let url = await chooseReportDestination() else { return }
            let snapshot = store.snapshot
            let status = installer.inspectStatus()
            let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                ?? "unknown"
            do {
                try await Task.detached(priority: .userInitiated) {
                    let report = DiagnosticsExporter.generate(snapshot: snapshot, appVersion: appVersion, installStatus: status)
                    try DiagnosticsExporter.encodeJSON(report).write(to: url, options: .atomic)
                }.value
                exportNotice = (strings.t("Diagnostics saved to \(url.lastPathComponent).",
                                          "诊断报告已保存到 \(url.lastPathComponent)。"), false)
            } catch {
                exportNotice = (
                    strings.t("Could not save the diagnostics report.", "无法保存诊断报告。") + " " + error.localizedDescription,
                    true
                )
            }
        }
    }

    private func chooseReportDestination() async -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"

        let panel = NSSavePanel()
        panel.title = strings.t("Export Diagnostics Report", "导出诊断报告")
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "brim-diagnostics-\(formatter.string(from: Date())).json"
        panel.canCreateDirectories = true
        let window = NSApp.keyWindow
        let response = await withCheckedContinuation { continuation in
            if let window {
                panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            } else {
                panel.begin { continuation.resume(returning: $0) }
            }
        }
        return response == .OK ? panel.url : nil
    }
}

struct DaemonServiceStatusRows: View {
    let status: DaemonInstallStatus
    let strings: BrimL10n

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(strings.t("Privileged helper", "特权助手"), present: status.helperInstalled)
            row(strings.t("LaunchDaemon plist", "守护进程配置文件"), present: status.plistInstalled)
            row(strings.t("Daemon socket", "守护进程套接字"), present: status.socketPresent)
        }
    }

    private func row(_ title: String, present: Bool) -> some View {
        LabeledContent(title) {
            Label(present ? strings.t("Present", "存在") : strings.t("Missing", "缺失"),
                  systemImage: present ? "checkmark.circle" : "minus.circle")
                .foregroundStyle(present ? Color.green : Color.secondary)
        }
    }
}

extension DaemonConnectionState {
    func daemonBadge(strings: BrimL10n) -> some View {
        let (label, icon, color): (String, String, Color) = switch self {
        case .connected: (strings.status.connected, "checkmark.circle.fill", .green)
        case .connecting: (strings.status.connecting, "arrow.clockwise", .secondary)
        case .daemonNotRunning: (strings.status.daemonUnavailable, "minus.circle", .secondary)
        case .permissionDenied: (strings.status.permissionDenied, "lock.circle", .orange)
        case .error: (strings.status.connectionError, "exclamationmark.circle", .orange)
        }
        return Label(label, systemImage: icon)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.08), in: Capsule())
    }
}

extension ChargeControlMode {
    func daemonLabel(strings: BrimL10n) -> String {
        switch self {
        case .legacy: strings.sections.legacyBackend
        case .firmware: strings.t("Firmware", "固件")
        case .native: strings.t("Native", "原生")
        case .adapter: strings.t("Adapter", "适配器")
        case .unsupported: strings.t("Unsupported", "不支持")
        case .unknown: strings.status.unknown
        }
    }
}

extension BrimL10n {
    func daemonFeedback(for error: any Error) -> (message: String, isError: Bool) {
        switch error as? DaemonInstallerError {
        case .userCancelled:
            (t("Administrator authorization was canceled.", "已取消管理员授权。"), false)
        case .missingBundledHelper:
            (t("The Brim helper is missing. Open a packaged copy of Brim.app and try again.",
               "缺少 Brim 助手。请打开已打包的 Brim.app 后重试。"), true)
        case let .commandFailed(exitCode, message):
            (t("Daemon command failed (exit code \(exitCode)).",
               "守护进程命令失败（退出码 \(exitCode)）。") + (message.isEmpty ? "" : " " + message), true)
        case nil:
            (errors.actionFailed + " " + error.localizedDescription, true)
        }
    }
}
