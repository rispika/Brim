import AppKit
import BrimCore
import SwiftUI

/// A segmented sub-page switcher used inside the merged Settings tabs, so six sidebar entries
/// still hold everything without nesting one `Form` inside another.
struct SettingsSubTabs<Selection: Hashable, Content: View>: View {
    let options: [(value: Selection, title: String)]
    @Binding var selection: Selection
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 6)

            content()
        }
    }
}

/// The restrained “open source & support Brim” page: no upsell, no locks, no banner — just the
/// facts, a star link, the notarized build link, and a way to buy the author a coffee.
struct OpenSourceSettingsView: View {
    @Bindable var preferences: AppPreferences
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme

    private var strings: BrimL10n { preferences.strings }

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        default: return "—"
        }
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        BrimGlyphMark(size: 26, accent: BrimPalette.charging(for: colorScheme))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(strings.t("Brim is 100% free and open source",
                                            "Brim 100% 开源免费"))
                                .font(.system(size: 13, weight: .semibold))
                            Text(strings.t(
                                "No subscription, no Pro tier, no telemetry. Every feature in Brim is free, forever.",
                                "无订阅、无 Pro 锁、不追踪任何数据。Brim 的全部功能永久免费。"
                            ))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 20) {
                        fact(strings.t("License", "许可协议"), "GPL-2.0")
                        fact(strings.t("Version", "版本"), version)
                        fact(strings.t("Built on", "基于"), "batt")
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            openURLIfPossible("https://github.com/rispika/Brim")
                        } label: {
                            Label(strings.t("Star on GitHub", "在 GitHub 点亮 Star"),
                                  systemImage: "star")
                        }
                        Button {
                            openURLIfPossible("https://github.com/rispika/Brim/releases/latest")
                        } label: {
                            Label(strings.t("Notarized Download", "下载签名公证版"),
                                  systemImage: "arrow.down.circle")
                        }
                        Button {
                            openURLIfPossible("https://github.com/sponsors/rispika")
                        } label: {
                            Label(strings.t("Buy the author a coffee", "请作者喝杯咖啡"),
                                  systemImage: "cup.and.saucer")
                        }
                        Spacer(minLength: 0)
                    }
                    .controlSize(.small)
                    .focusEffectDisabled()
                }
                .padding(.vertical, 4)
            } header: {
                Label(strings.t("Open Source & Support Brim", "开源与支持 Brim"),
                      systemImage: "heart")
            }

            Section(strings.t("What stays free", "永久免费的功能")) {
                ForEach(freeFeatures, id: \.self) { feature in
                    Label(feature, systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11.5))
                }
            }

            Section(strings.t("Ways to help", "支持 Brim 的方式")) {
                SettingsNote(text: strings.t(
                    "Starring the repository helps other people find Brim, and a packaged release is what keeps the signed, notarized build available.",
                    "点亮 Star 能让更多人发现 Brim；使用打包发行版则能让签名公证版持续可用。"
                ), symbol: "hand.thumbsup")
                SettingsNote(text: strings.t(
                    "Brim builds on batt by Charlie Chiang. Thanks to everyone who reports hardware behavior.",
                    "Brim 基于 Charlie Chiang 的 batt 构建。感谢每一位反馈硬件行为的用户。"
                ), symbol: "person.2")
            }
        }
        .formStyle(.grouped)
        .focusEffectDisabled()
    }

    private var freeFeatures: [String] {
        [
            strings.t("Sailing Mode with a visible charge lane", "带可见航道的巡航模式"),
            strings.t("Heat protection, sleep guard, auto discharge", "高温保护、睡眠防充、自动放电"),
            strings.t("Four-phase battery calibration", "四阶段电池校准"),
            strings.t("Cell voltage balance and USB-C PD details", "电芯电压均衡与 USB-C PD 详情"),
            strings.t("30-day history and report cards", "30 天历史与体检分享卡"),
            strings.t("Apple Shortcuts and global hotkeys", "Apple 快捷指令与全局热键"),
        ]
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
        }
    }

    private func openURLIfPossible(_ string: String) {
        guard let url = URL(string: string) else { return }
        openURL(url)
    }
}
