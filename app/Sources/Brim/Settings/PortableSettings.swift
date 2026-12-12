import AppKit
import BrimCore
import SwiftUI
import UniformTypeIdentifiers

struct PortableSettings: View {
    let store: BrimStore
    let preferences: AppPreferences
    private var strings: BrimL10n { preferences.strings }
    private var client: DaemonClient { DaemonClient(socketPath: store.socketPath) }
    @State private var preview: Preview?
    @State private var notice = ""
    @State private var busy = false

    private struct Preview: Identifiable {
        let id = UUID()
        let data: Data
        let fields: [String]
        let blocked: Bool
    }

    var body: some View {
        Section(strings.t("Portable settings", "配置迁移")) {
            SettingsNote(text: strings.t(
                "Includes charging policies, profiles, schedules and alerts. Wi-Fi profiles are disabled and their SSIDs removed. Review names before sharing.",
                "包含充电策略、情景、调度与提醒。Wi-Fi 情景将停用并移除 SSID。分享前请检查自定义名称。"))
            HStack {
                Button(strings.t("Export settings…", "导出配置包…")) { run(exportFile) }
                Button(strings.t("Import settings…", "导入配置包…")) { run(previewFile) }
                if busy { ProgressView().controlSize(.small) }
            }.disabled(busy || store.connection != .connected)
            if !notice.isEmpty { Text(notice).textSelection(.enabled) }
        }
        .sheet(item: $preview) { item in
            VStack(alignment: .leading, spacing: 14) {
                Text(strings.t("Review changes", "预览差异")).font(.title2)
                Text(strings.t("These fields will be replaced.", "以下字段将被替换。"))
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.fields.joined(separator: "\n")).monospacedDigit().textSelection(.enabled)
                        DisclosureGroup(strings.t("Review incoming JSON", "查看待导入的 JSON")) {
                            Text(String(decoding: item.data, as: UTF8.self)).font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 230)
                if item.blocked {
                    Label(strings.t("Finish or cancel temporary charging actions before importing.",
                                    "请先结束或取消临时充电操作，再导入配置。"), systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button(strings.t("Cancel", "取消")) { preview = nil }.keyboardShortcut(.cancelAction)
                    Button(strings.t("Apply changes", "应用更改")) {
                        preview = nil
                        run {
                            let result = try await client.importSettings(item.data, dryRun: false, current: preferences.notifications)
                            preferences.notifications = result.notifications
                            await store.loadSchedules()
                            notice = strings.t("Settings imported.", "已导入配置。")
                        }
                    }.buttonStyle(.borderedProminent).disabled(item.blocked)
                }
            }.padding(22).frame(width: 410)
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        notice = ""
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { notice = strings.t("Could not transfer settings. ", "配置迁移失败。") + error.localizedDescription }
        }
    }

    private func exportFile() async throws {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "brim.json"
        panel.allowedContentTypes = [.json]
        guard await panel.begin() == .OK, let url = panel.url else { return }
        let data = try await client.exportSettings(notifications: preferences.notifications)
        try data.write(to: url, options: .atomic)
        notice = strings.t("Settings exported.", "已导出配置。")
    }

    private func previewFile() async throws {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard await panel.begin() == .OK, let url = panel.url else { return }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 1_048_577) ?? Data()
        guard data.count <= 1_048_576 else { throw CocoaError(.fileReadTooLarge) }
        let result = try await client.importSettings(data, dryRun: true, current: preferences.notifications)
        if result.changed.isEmpty { notice = strings.t("Settings already match.", "配置相同，无需更改。") }
        else {
            let current = try await client.exportSettings(notifications: preferences.notifications)
            let fields = try SettingsDiff(strings: strings).rows(result.changed, from: current, to: data)
            preview = Preview(data: data, fields: fields, blocked: result.temporaryActionConflict == true)
        }
    }
}

struct CommunitySection: View {
    let store: BrimStore
    let strings: BrimL10n
    @State private var notice = ""

    var body: some View {
        Section(strings.t("Community compatibility report", "社区硬件兼容报告")) {
            SettingsNote(text: strings.t("Only model, OS, charging capabilities and USB-C PD data are included.",
                                        "仅包含机型、系统版本、充电能力和 USB-C PD 数据。"))
            HStack {
                Button(strings.t("Copy Markdown + JSON", "复制 Markdown + JSON")) {
                    do {
                        let report = DiagnosticsExporter.community(snapshot: store.snapshot)
                        let json = String(decoding: try report.json(), as: UTF8.self)
                        NSPasteboard.general.clearContents()
                        let copied = NSPasteboard.general.setString(report.markdown + "\n\n```json\n" + json + "\n```", forType: .string)
                        notice = copied ? strings.t("Copied for GitHub Issues.", "已复制，可粘贴到 GitHub Issues。")
                                        : strings.t("Copy failed.", "复制失败。")
                    } catch { notice = error.localizedDescription }
                }
                Button(strings.t("Save both…", "保存两种格式…")) {
                    Task {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.canCreateDirectories = true
                        guard await panel.begin() == .OK, let url = panel.url else { return }
                        let report = DiagnosticsExporter.community(snapshot: store.snapshot)
                        let base = url.appendingPathComponent("brim-compatibility-\(Int(Date().timeIntervalSince1970))")
                        do {
                            try report.json().write(to: base.appendingPathExtension("json"), options: .withoutOverwriting)
                            try Data(report.markdown.utf8).write(to: base.appendingPathExtension("md"), options: .withoutOverwriting)
                            notice = strings.t("Both reports saved.", "已保存两份报告。")
                        } catch { notice = error.localizedDescription }
                    }
                }
            }.disabled(store.snapshot?.state == nil)
            if !notice.isEmpty { Text(notice) }
        }
    }
}
