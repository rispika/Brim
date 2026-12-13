import AppKit
import BrimCore
import SwiftUI

struct ChargingConflictView: View {
    let store: BrimStore
    let strings: BrimL10n
    var includeOptimized = true
    @State private var conflicts: [ChargingConflict] = []
    @State private var optimized = false
    @State private var systemLimit: Int?
    @State private var copied: ChargingConflict?
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if includeOptimized && optimized {
                Text(strings.t("Turn off Optimized Battery Charging.", "请关闭优化电池充电。"))
            }
            if #available(macOS 26.4, *), store.snapshot?.state?.chargeControlMode != .native {
                if let systemLimit {
                    Text(systemLimit < 100
                         ? strings.t("macOS limit \(systemLimit)%. Set it to 100% to avoid competing limits.",
                                     "系统上限为 \(systemLimit)%。请调至 100% 避免与 Brim 冲突。")
                         : strings.t("macOS charge limit is off.", "系统充电上限已关闭。"))
                } else {
                    Text(strings.t("Check that the macOS 80% charge limit is off.", "请确认系统 80% 充电上限已关闭。"))
                }
            }
            if !conflicts.isEmpty {
                Text(strings.t("Stop other limiters. Remove persistent helpers in their own apps.",
                               "请停止其他限充工具，并在原应用内卸载常驻助手。"))
                ForEach(conflicts, id: \.self) { conflict in
                    HStack {
                        Text(conflict.rawValue).bold()
                        Spacer()
                        Button(copied == conflict ? strings.t("Copied", "已复制") : strings.t("Copy stop command", "复制停止命令")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(conflict.stopCommand, forType: .string)
                            copied = conflict
                        }
                        .help(conflict.stopCommand)
                    }
                }
            }
            HStack {
                if includeOptimized, let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                    Link(strings.onboarding.openBatterySettings, destination: url)
                }
                Button(strings.t("Scan again", "重新扫描")) { revision += 1 }
            }
        }
        .font(.callout)
        .controlSize(.small)
        .task(id: revision) {
            let installer = DaemonInstaller()
            optimized = installer.detectOptimizedBatteryChargingConflict()
            conflicts = await installer.chargingConflicts()
            if #available(macOS 26.4, *) {
                systemLimit = try? await DaemonClient(socketPath: store.socketPath).systemChargeLimit()
            }
        }
    }
}

enum BrimVersion {
    static var bundled: String? {
        let value = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    static func normalized(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
    }

    static func mismatch(_ expected: String?, _ running: String?) -> Bool {
        guard let expected, let running, !expected.isEmpty, !running.isEmpty else { return false }
        return normalized(expected) != normalized(running)
    }

    static func isNewer(_ tag: String, than version: String) -> Bool {
        guard let lhs = parse(tag), let rhs = parse(version) else { return false }
        for (a, b) in zip(lhs.core, rhs.core) where a != b { return greater(a, b) }
        if lhs.pre.isEmpty != rhs.pre.isEmpty { return lhs.pre.isEmpty }
        for (a, b) in zip(lhs.pre, rhs.pre) where a != b {
            let x = a.allSatisfy(\.isNumber), y = b.allSatisfy(\.isNumber)
            if x != y { return y }
            return x ? greater(a, b) : a > b
        }
        return lhs.pre.count > rhs.pre.count
    }

    private static func greater(_ a: Substring, _ b: Substring) -> Bool {
        a.count == b.count ? a > b : a.count > b.count
    }

    private static func parse(_ value: String) -> (core: [Substring], pre: [Substring])? {
        let parts = normalized(value).split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        func valid(_ item: Substring) -> Bool {
            !item.isEmpty && item.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        if parts.count == 2 && !parts[1].split(separator: ".", omittingEmptySubsequences: false).allSatisfy(valid) { return nil }
        let main = parts[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = main[0].split(separator: ".", omittingEmptySubsequences: false)
        let pre = main.count == 2 ? main[1].split(separator: ".", omittingEmptySubsequences: false) : []
        guard core.count == 3, core.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              (core + pre).allSatisfy({ valid($0) && !($0.count > 1 && $0.first == "0" && $0.allSatisfy(\.isNumber)) })
        else { return nil }
        return (core, pre)
    }
}

struct DaemonVersionBanner: View {
    let store: BrimStore
    let strings: BrimL10n
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        let expected = BrimVersion.bundled ?? BrimRelease.expectedDaemonVersion
        if let running = store.snapshot?.state?.version,
           BrimVersion.mismatch(expected, running) {
            VStack(alignment: .leading, spacing: 6) {
                Label(strings.t("Daemon \(running) differs from Brim \(expected).",
                                "守护进程 \(running) 与 Brim \(expected) 版本不一致。"), systemImage: "exclamationmark.triangle")
                Button(strings.t("Update daemon to \(expected)", "更新守护进程至 \(expected)")) {
                    busy = true
                    failure = nil
                    Task {
                        defer { busy = false }
                        do {
                            try await DaemonInstaller().installDaemon()
                            store.retry()
                        } catch { failure = strings.daemonFeedback(for: error).message }
                    }
                }.disabled(busy)
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .brimGlassCard(horizontalPadding: 12, verticalPadding: 10)
        }
    }
}

struct ReleaseCheck: View {
    let strings: BrimL10n
    @State private var checking = false
    @State private var releaseURL: URL?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading) {
            Button(strings.t("Check for updates", "检查更新")) {
                checking = true
                releaseURL = nil
                message = nil
                Task {
                    defer { checking = false }
                    do {
                        struct Release: Decodable { let tag_name: String; let html_url: URL }
                        let url = URL(string: "https://api.github.com/repos/rispika/Brim/releases/latest")!
                        var request = URLRequest(url: url, timeoutInterval: 10)
                        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                        request.setValue("Brim/" + BrimRelease.expectedDaemonVersion, forHTTPHeaderField: "User-Agent")
                        let (data, response) = try await URLSession.shared.data(for: request)
                        let status = (response as? HTTPURLResponse)?.statusCode
                        if status == 403 || status == 429 {
                            message = strings.t("GitHub request limit reached. Try again later.", "GitHub 请求已达上限，请稍后重试。")
                            return
                        }
                        guard status == 200 else { throw URLError(.badServerResponse) }
                        let release = try JSONDecoder().decode(Release.self, from: data)
                        let tag = release.tag_name
                        if !BrimVersion.isNewer(tag, than: BrimVersion.bundled ?? BrimRelease.expectedDaemonVersion) {
                            message = strings.t("Up to date", "已是最新版本")
                        } else {
                            releaseURL = release.html_url
                            message = strings.t("Latest release: \(tag)", "最新版本：\(tag)")
                        }
                    } catch let error as URLError where error.code == .notConnectedToInternet {
                        message = strings.t("Offline. Check your connection.", "网络离线，请检查连接。")
                    } catch { message = strings.t("Could not check GitHub Releases.", "无法查询 GitHub 发布页。") }
                }
            }.disabled(checking)
            if let message {
                if let releaseURL { Link(message, destination: releaseURL) } else { Text(message) }
            }
            Text(strings.t("Check the release notes for Developer ID signing and notarization status.",
                           "请在发布说明中确认该版本的 Developer ID 签名与公证状态。"))
                .foregroundStyle(.secondary)
        }.font(.callout)
    }
}
