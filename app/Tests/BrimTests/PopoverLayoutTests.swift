import BrimCore
import SwiftUI
import Testing
@testable import Brim

/// The 2.0 popover has to fit its two adaptive primary buttons and the precision slider inside a
/// 352 pt panel with 11 pt side insets, in English and Simplified Chinese, with no `…` truncation.
/// These are the measurements that catch a longer translation before it ships.
@MainActor
struct PopoverLayoutTests {
    private let innerWidth = BrimGlass.panelWidth - 2 * BrimGlass.popoverHorizontalPadding

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func splitPrimaryButtonsStayInsideThePanel(language: AppLanguage) {
        let strings = BrimL10n(language: language)
        let pairs = [
            (strings.t("Top Up", "单次充满"), strings.actions.discharge),
            (strings.t("Top Up", "单次充满"), strings.t("Pause Limit", "暂停限充")),
            (strings.dashboard.lowPowerMode, strings.t("Top Energy Users", "高耗能应用")),
        ]
        for (left, right) in pairs {
            let row = HStack(spacing: 7) {
                SplitActionButton(title: left, symbol: "bolt.fill", active: false, tint: .green,
                                  disabled: false, help: "", primaryAction: {}) { EmptyView() }
                SplitActionButton(title: right, symbol: "arrow.down.circle", active: false,
                                  tint: .orange, disabled: false, help: "",
                                  primaryAction: {}) { EmptyView() }
            }
            let size = NSHostingController(rootView: row)
                .sizeThatFits(in: CGSize(width: innerWidth, height: 200))
            #expect(abs(size.width - innerWidth) < 0.5, "row width \(size.width) for \(left)/\(right)")
            #expect(size.height <= 34, "row height \(size.height) for \(left)/\(right)")
        }
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func plainPrimaryButtonFitsHalfThePanel(language: AppLanguage) {
        let strings = BrimL10n(language: language)
        for title in [strings.dashboard.lowPowerMode, strings.t("Top Energy Users", "高耗能应用")] {
            let button = SplitActionButton(
                title: title, symbol: "leaf", active: false, tint: .orange, disabled: false,
                help: "", primaryAction: {}
            )
            let size = NSHostingController(rootView: button)
                .sizeThatFits(in: CGSize(width: (innerWidth - 7) / 2, height: 200))
            #expect(size.width <= (innerWidth - 7) / 2 + 0.5, "\(title) grew to \(size.width)")
            #expect(size.height <= 34, "\(title) grew to \(size.height)")
        }
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func heroCardFitsThePanelWithItsSlider(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let state = try JSONDecoder().decode(TelemetryState.self, from: Data("""
        {
            "currentCharge": 78,
            "pluggedIn": true,
            "upperLimit": 80,
            "lowerLimit": 75,
            "chargeControlMode": "legacy",
            "capabilities": {
                "chargingControl": true,
                "chargeControlMode": "legacy",
                "sleepHooks": true,
                "magSafeLED": true,
                "adapterControl": true,
                "calibration": true
            },
            "version": "test",
            "updatedAt": "2026-12-08T23:00:00Z"
        }
        """.utf8))
        let card = ChargeHeroCard(
            actions: PopoverActions(store: BrimStore()),
            state: state,
            power: nil,
            hasCalibration: false,
            preferences: AppPreferences(defaults: UserDefaults(suiteName: "dev.brim.test.layout.\(language.rawValue)")!),
            isPopoverOpen: true
        )
        let size = NSHostingController(rootView: card)
            .sizeThatFits(in: CGSize(width: innerWidth, height: .greatestFiniteMagnitude))
        #expect(abs(size.width - innerWidth) < 0.5, "hero width \(size.width)")
        // Hero reading + slider + tick row must stay under the 380–440 pt preset budget.
        #expect(size.height < 220, "hero card height \(size.height)")
    }

    @Test
    func everyMenuBarStyleRendersSomething() {
        let l10n = BrimL10n(language: .english)
        for style in MenuBarIconStyle.allCases {
            let content = MenuBarIconRenderer.render(
                MenuBarRenderState(style: style, chargePercent: 78, statusMode: .holding),
                l10n: l10n
            )
            #expect(content.image != nil || !content.title.isEmpty, "\(style.rawValue) drew nothing")
        }
        // The two new compact styles must carry both readings at once.
        let compact = MenuBarIconRenderer.render(
            MenuBarRenderState(style: .percentAndPower, chargePercent: 80, statusMode: .charging,
                               batteryPowerWatts: 14.2, systemPowerWatts: 41),
            l10n: l10n
        )
        #expect(compact.title.hasPrefix("80%"))
        #expect(compact.title.contains("·"))
        #expect(compact.title.contains("W"))
    }
}

/// The dashboard hero packs a health ring, three meters and a toolbar button into one banner, so
/// it is the layout most likely to overflow at the window's minimum width.
@MainActor
struct DashboardHeroLayoutTests {
    private func snapshot() throws -> TelemetrySnapshot {
        try JSONDecoder().decode(TelemetrySnapshot.self, from: Data("""
        {
            "power": {
                "Adapter": {"InputVoltage": 20.1, "InputAmperage": 3.3, "RatedWatts": 67},
                "Battery": {"CycleCount": 35, "DesignCycleCount": 1000, "MaxCapacity": 8365,
                            "DesignCapacity": 8579, "CellVoltagesMV": [4112, 4108, 4104],
                            "CellImbalanceMV": 8, "InternalResistanceMOhm": 58},
                "Calculations": {"ACPower": 67, "BatteryPower": 18.4, "SystemPower": 48.6,
                                 "HealthByMaxCapacity": 97}
            },
            "state": {
                "currentCharge": 80,
                "pluggedIn": true,
                "upperLimit": 80,
                "lowerLimit": 75,
                "chargeControlMode": "legacy",
                "capabilities": {
                    "chargingControl": true, "chargeControlMode": "legacy", "sleepHooks": true,
                    "magSafeLED": true, "adapterControl": true, "calibration": true
                },
                "version": "test",
                "updatedAt": "2026-12-08T23:00:00Z"
            }
        }
        """.utf8))
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func heroBannerFitsTheMinimumWindowWidth(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        // 760 pt window minus 20 pt side padding, in either one- or two-column chart layouts.
        for width in [720.0, 520.0] {
            let hero = DashboardHealthHero(
                snapshot: try snapshot(), strings: strings, temperatureUnit: .celsius,
                onGenerateShareCard: {}
            )
            let size = NSHostingController(rootView: hero)
                .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(abs(size.width - width) < 0.5, "hero width \(size.width) at \(width)")
            #expect(size.height <= 240, "hero height \(size.height) at \(width)")
        }
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func liveQuadrantsFitASingleColumn(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let power = try snapshot().power
        for width in [340.0, 520.0] {
            let cells = CellBalanceQuadrant(battery: power?.battery, strings: strings)
            let cellsSize = NSHostingController(rootView: cells)
                .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(abs(cellsSize.width - width) < 0.5)
            let pd = PDProfileQuadrant(power: power, strings: strings)
            let pdSize = NSHostingController(rootView: pd)
                .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(abs(pdSize.width - width) < 0.5)
        }
    }
}
