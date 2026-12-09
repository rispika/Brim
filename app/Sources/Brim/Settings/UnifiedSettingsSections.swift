import AppKit
import BrimCore
import SwiftUI

/// A segmented sub-page switcher used inside the merged Settings tabs, so six sidebar entries
/// still hold everything without nesting one `Form` inside another.
struct SettingsSubTabs<Selection: Hashable, Content: View>: View {
    let options: [(value: Selection, title: String)]
    @Binding var selection: Selection
    @ViewBuilder let content: () -> Content

    @Namespace private var pill
    @State private var hoveredOption: Selection?
    @FocusState private var focusedOption: Selection?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 6)

            content()
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredOption == option.value
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focusedOption, equals: option.value)
                .onKeyPress(.leftArrow) { move(from: option.value, by: -1) }
                .onKeyPress(.rightArrow) { move(from: option.value, by: 1) }
                .background {
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                        .opacity(isHovered && !isSelected ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
                }
                .background {
                    if isSelected {
                        Color.clear.matchedGeometryEffect(id: "selection", in: pill)
                    }
                }
                .onHover { hovering in
                    if hovering {
                        hoveredOption = option.value
                    } else if hoveredOption == option.value {
                        hoveredOption = nil
                    }
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .frame(height: 24)
        .background {
            if options.contains(where: { $0.value == selection }) {
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.15) : Color.white.opacity(0.88))
                    .overlay {
                        Capsule().strokeBorder(BrimGlass.specularRim(for: colorScheme, emphasis: 0.72), lineWidth: 0.5)
                    }
                    .matchedGeometryEffect(id: "selection", in: pill, isSource: false)
                    .allowsHitTesting(false)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07), in: Capsule())
        .animation(reduceMotion ? nil : .spring(duration: 0.20, bounce: 0), value: selection)
        .accessibilityElement(children: .contain)
    }

    private func move(from value: Selection, by offset: Int) -> KeyPress.Result {
        guard let index = options.firstIndex(where: { $0.value == value }),
              options.indices.contains(index + offset) else { return .ignored }
        let next = options[index + offset].value
        selection = next
        focusedOption = next
        return .handled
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

                    actionRow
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

    var actionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                starButton
                downloadButton
                sponsorButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    starButton
                    downloadButton
                }
                sponsorButton
            }
            VStack(alignment: .leading, spacing: 8) {
                starButton
                downloadButton
                sponsorButton
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private var starButton: some View {
        Button {
            openURLIfPossible("https://github.com/rispika/Brim")
        } label: {
            Label(strings.t("Star on GitHub", "在 GitHub 点亮 Star"), systemImage: "star")
        }
    }

    private var downloadButton: some View {
        Button {
            openURLIfPossible("https://github.com/rispika/Brim/releases/latest")
        } label: {
            Label(strings.t("Notarized Download", "下载签名公证版"), systemImage: "arrow.down.circle")
        }
    }

    private var sponsorButton: some View {
        Button {
            openURLIfPossible("https://github.com/sponsors/rispika")
        } label: {
            Label(strings.t("Buy the author a coffee", "请作者喝杯咖啡"), systemImage: "cup.and.saucer")
        }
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
