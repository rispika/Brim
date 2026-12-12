import AppKit
import BrimCore
import SwiftUI
import Testing
@testable import Brim

@MainActor
struct MotionPolishTests {
    private let panelWidth: CGFloat = 352

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func batteryDetailsRenderInAllDisclosureStates(language: AppLanguage) throws {
        let suite = "dev.brim.test.motion.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.language = language
        let actions = PopoverActions(store: BrimStore())

        let heights = try [(false, false), (true, false), (true, true)].map { expanded, technical in
            let footer = LiveMetricsFooter(
                actions: actions, preferences: preferences,
                isExpanded: expanded, showsTechnicalDetail: technical
            )
            return try renderedHeight(footer.environment(\.locale, preferences.strings.locale))
        }
        #expect(heights[0] < heights[1])
        #expect(heights[1] < heights[2])
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func energyConsumersRenderCollapsedAndExpanded(language: AppLanguage) throws {
        let panelState = PanelState()
        let strings = BrimL10n(language: language)
        let section = EnergyConsumersSection(panelState: panelState, strings: strings)
            .environment(\.locale, strings.locale)

        let collapsed = try renderedHeight(section)
        panelState.isEnergyExpanded = true
        let expanded = try renderedHeight(section)
        #expect(collapsed < expanded)
    }

    @Test
    func panelShrinksFasterThanItGrows() {
        let grow = MenuBarController.panelResizeDuration(from: 352, to: 440)
        let shrink = MenuBarController.panelResizeDuration(from: 440, to: 352)
        #expect(0 < shrink)
        #expect(shrink < grow)
        #expect(grow <= 0.20)
        #expect(shrink <= 0.20)
    }

    private func renderedHeight(_ view: some View) throws -> Int {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: panelWidth, height: nil)
        let image = try #require(renderer.cgImage)
        #expect(image.width == Int(panelWidth))
        #expect(image.height >= 36)
        return image.height
    }
}
