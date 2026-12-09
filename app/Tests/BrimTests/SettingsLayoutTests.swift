import AppKit
import BrimCore
import SwiftUI
import Testing
@testable import Brim

@MainActor
struct SettingsLayoutTests {
    nonisolated private static let languages: [AppLanguage] = [.english, .simplifiedChinese]
    nonisolated private static let schemes: [ColorScheme] = [.light, .dark]
    private let minimumWindowSize = CGSize(width: 760, height: 520)
    private let detailWidth: CGFloat = 538

    @Test(arguments: languages)
    func sidebarTitlesFitOnOneLine(language: AppLanguage) {
        let strings = BrimL10n(language: language)
        let availableWidth = CGFloat(222) - 2 * SettingsMetrics.cardInset
            - 2 * SettingsMetrics.sidebarListInset - 2 * SettingsMetrics.sidebarRowInset
            - SettingsMetrics.sidebarIconWidth - SettingsMetrics.sidebarIconSpacing

        #expect(SettingsMetrics.sidebarWidth == 222)
        #expect(SettingsSection.allCases.count == 6)
        #expect(SettingsSection.support.title(strings) == strings.t("General & Support", "通用与支持"))
        for section in SettingsSection.allCases {
            let title = section.title(strings)
            let text = Text(title)
                .font(.system(size: SettingsMetrics.sidebarTitleSize, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
            let size = NSHostingController(rootView: text)
                .sizeThatFits(in: CGSize(width: availableWidth, height: 30))
            #expect(size.width > 0 && size.width <= availableWidth, "\(title) needs \(size.width) pt of \(availableWidth) pt")
        }
    }

    @Test(arguments: languages, schemes)
    func settingsWindowFitsItsMinimumSize(language: AppLanguage, scheme: ColorScheme) throws {
        let defaults = try testDefaults()
        let preferences = AppPreferences(defaults: defaults)
        preferences.language = language
        let store = BrimStore()
        let settings = SettingsView(
            store: store, preferences: preferences, loginItemService: LoginItemService(),
            notificationService: NotificationService(), globalHotkeyService: GlobalHotkeyService(defaults: defaults)
        ) {
            DiagnosticsSettingsView(store: store, preferences: preferences, onOpenOnboarding: {})
        }

        let content = settings.environment(\.colorScheme, scheme)
        #expect(NSHostingController(rootView: content).sizeThatFits(in: minimumWindowSize) == minimumWindowSize)

        let host = NSHostingView(rootView: content)
        host.frame.size = minimumWindowSize
        host.layoutSubtreeIfNeeded()
        let image = try renderedBitmap(of: host)
        let sampleX = image.pixelsWide / 2
        let insideY = 20 * image.pixelsHigh / Int(minimumWindowSize.height)
        let inside = try #require(image.colorAt(x: sampleX, y: insideY))
        #expect(inside.alphaComponent > 0.4)
        if #available(macOS 26.0, *) {
            let margin = try #require(image.colorAt(x: sampleX, y: insideY / 4))
            #expect(margin.alphaComponent < 0.1)
            let cornerX = 224 * image.pixelsWide / Int(minimumWindowSize.width)
            let cornerY = 12 * image.pixelsHigh / Int(minimumWindowSize.height)
            let corner = try #require(image.colorAt(x: cornerX, y: cornerY))
            #expect(corner.alphaComponent < 0.1)
        }
    }

    @Test(arguments: languages, schemes)
    func segmentedSubTabsLeaveSpaceForContent(language: AppLanguage, scheme: ColorScheme) throws {
        let strings = BrimL10n(language: language)
        let groups: [[(value: SettingsSubPage, title: String)]] = [
            [(.primary, strings.t("Schedule", "定时任务")), (.secondary, strings.t("Calibration", "电池校准"))],
            [(.primary, strings.t("General", "通用")), (.secondary, strings.t("Diagnostics", "诊断")),
             (.tertiary, strings.t("Open Source", "开源与支持"))],
        ]

        for options in groups {
            for option in options {
                var contentFrame: CGRect?
                let tabs = SettingsSubTabs(options: options, selection: .constant(option.value)) {
                    Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        contentFrame = $0
                    }
                }
                let host = NSHostingView(rootView: tabs.environment(\.colorScheme, scheme))
                host.frame.size = CGSize(width: detailWidth - SettingsMetrics.cardInset, height: 430)
                host.layoutSubtreeIfNeeded()

                let frame = try #require(contentFrame)
                #expect(abs(frame.minY - 46) < 0.5)
                #expect(abs(frame.width - host.bounds.width) < 0.5)
                #expect(abs(frame.maxY - host.bounds.height) < 0.5)

                let image = try renderedBitmap(of: host)
                let stripInset: CGFloat = 18 + 3
                let segmentWidth = (host.bounds.width - 2 * stripInset) / CGFloat(options.count)
                let scale = CGFloat(image.pixelsWide) / host.bounds.width
                for (index, segment) in options.enumerated() {
                    let centerX = stripInset + (CGFloat(index) + 0.5) * segmentWidth
                    let fill = try #require(image.colorAt(x: Int(centerX * scale), y: Int(15 * scale)))
                    #expect((fill.alphaComponent > 0.12) == (segment.value == option.value))
                }
            }
        }
    }

    @Test(arguments: languages, schemes)
    func generalAndOpenSourceFitTheDetailPane(language: AppLanguage, scheme: ColorScheme) throws {
        let preferences = AppPreferences(defaults: try testDefaults())
        preferences.language = language
        let general = GeneralSettingsView(store: BrimStore(), preferences: preferences, loginItemService: LoginItemService())
        let openSource = OpenSourceSettingsView(preferences: preferences)

        for width in [detailWidth, detailWidth - SettingsMetrics.cardInset] {
            let proposal = CGSize(width: width, height: 430)
            #expect(fits(general.environment(\.colorScheme, scheme), in: proposal))
            #expect(fits(openSource.environment(\.colorScheme, scheme), in: proposal))
        }

        let row = NSHostingController(rootView: openSource.actionRow.environment(\.colorScheme, scheme))
        let wide = row.sizeThatFits(in: CGSize(width: 538, height: 120))
        let withinForm = row.sizeThatFits(in: CGSize(width: 470, height: 120))
        let narrow = row.sizeThatFits(in: CGSize(width: 230, height: 120))
        #expect(wide.width <= 538 && wide.height > 0 && wide.height < 32, "wide row measured \(wide)")
        #expect(withinForm.width <= 470 && withinForm.height <= 2 * wide.height + 8,
                "form row measured \(withinForm) with a single row height of \(wide.height)")
        #expect(narrow.width <= 230 && narrow.height > wide.height, "narrow row measured \(narrow)")
    }

    private func fits(_ view: some View, in proposal: CGSize) -> Bool {
        let size = NSHostingController(rootView: view).sizeThatFits(in: proposal)
        return abs(size.width - proposal.width) < 0.5 && size.height > 0 && size.height <= proposal.height
    }

    private func renderedBitmap(of host: NSView) throws -> NSBitmapImageRep {
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    private func testDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "dev.brim.test.settings-layout.\(UUID().uuidString)"))
    }
}
