@testable import BrimCore
import Foundation
import Testing

@MainActor
struct AppPreferencesTests {
    // MARK: Helpers

    private func makeDefaults() -> UserDefaults {
        let suite = "dev.brim.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    // MARK: Defaults

    @Test
    func defaultsMatchDocumentedStartingPoint() {
        let prefs = AppPreferences(defaults: makeDefaults())

        #expect(prefs.menuBarStyle == .batteryAndPercent)
        #expect(prefs.temperatureUnit == .celsius)
        #expect(prefs.language == .system)
        #expect(prefs.preferHardwareCharge == false)
        #expect(prefs.showPowerFlowInPopover == true)
        #expect(prefs.showEnergySectionInPopover == true)
        #expect(prefs.showMetricsFooterInPopover == true)
        #expect(!prefs.showDockIcon)
        #expect(!prefs.hideMenuBarIcon)
        #expect(!prefs.compactPopoverMode)
        #expect(prefs.showPowerModeInPopover)
        #expect(prefs.popoverWidgetOrder == [.powerFlow, .powerMode, .energyConsumers, .specifications])
        #expect(prefs.notifications == NotificationPreferences())
        #expect(prefs.onboardingCompleted == false)
    }

    @Test
    func notificationDefaults() {
        let notifications = NotificationPreferences()
        #expect(notifications.enabled)
        #expect(notifications.onTopUpComplete)
        #expect(notifications.onHeatProtection)
        #expect(notifications.onCalibration)
        #expect(notifications.onSchedule == false)
        #expect(notifications.onDaemonDisconnect)
    }

    // MARK: Persistence

    @Test
    func valuesPersistAcrossInstancesSharingASuite() {
        let defaults = makeDefaults()
        let first = AppPreferences(defaults: defaults)

        first.menuBarStyle = .ring
        first.temperatureUnit = .fahrenheit
        first.language = .simplifiedChinese
        first.preferHardwareCharge = true
        first.showPowerFlowInPopover = false
        first.showEnergySectionInPopover = false
        first.showMetricsFooterInPopover = false
        first.showDockIcon = true
        first.hideMenuBarIcon = true
        first.compactPopoverMode = true
        first.showPowerModeInPopover = false
        first.popoverWidgetOrder = [.powerMode, .energyConsumers, .specifications, .powerFlow]
        first.notifications = NotificationPreferences(
            enabled: false, onTopUpComplete: false, onHeatProtection: true,
            onCalibration: false, onSchedule: true, onDaemonDisconnect: false)
        first.onboardingCompleted = true

        let second = AppPreferences(defaults: defaults)
        #expect(second.menuBarStyle == .ring)
        #expect(second.temperatureUnit == .fahrenheit)
        #expect(second.language == .simplifiedChinese)
        #expect(second.preferHardwareCharge == true)
        #expect(second.showPowerFlowInPopover == false)
        #expect(second.showEnergySectionInPopover == false)
        #expect(second.showMetricsFooterInPopover == false)
        #expect(second.showDockIcon)
        #expect(second.hideMenuBarIcon)
        #expect(second.compactPopoverMode)
        #expect(!second.showPowerModeInPopover)
        #expect(second.popoverWidgetOrder == first.popoverWidgetOrder)
        #expect(second.notifications == first.notifications)
        #expect(second.onboardingCompleted == true)
    }

    @Test
    func writesUseThePrefixedKeysOnly() {
        let defaults = makeDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.menuBarStyle = .percentOnly

        #expect(defaults.string(forKey: "dev.brim.pref.menuBarStyle") == "percentOnly")
        for key in AppPreferenceKey.allCases {
            #expect(key.rawValue.hasPrefix(AppPreferences.keyPrefix))
        }
        #expect(AppPreferenceKey.allCases.count == 15)
    }

    // MARK: Reset

    @Test
    func resetToDefaultsRestoresValuesAndClearsStorage() {
        let defaults = makeDefaults()
        let prefs = AppPreferences(defaults: defaults)

        prefs.menuBarStyle = .livePower
        prefs.temperatureUnit = .fahrenheit
        prefs.language = .english
        prefs.preferHardwareCharge = true
        prefs.showPowerFlowInPopover = false
        prefs.showDockIcon = true
        prefs.hideMenuBarIcon = true
        prefs.compactPopoverMode = true
        prefs.showPowerModeInPopover = false
        prefs.popoverWidgetOrder = [.powerMode, .energyConsumers, .specifications, .powerFlow]
        prefs.notifications.enabled = false
        prefs.onboardingCompleted = true

        prefs.resetToDefaults()

        #expect(prefs.menuBarStyle == .batteryAndPercent)
        #expect(prefs.temperatureUnit == .celsius)
        #expect(prefs.language == .system)
        #expect(prefs.preferHardwareCharge == false)
        #expect(prefs.showPowerFlowInPopover == true)
        #expect(prefs.showEnergySectionInPopover == true)
        #expect(prefs.showMetricsFooterInPopover == true)
        #expect(!prefs.showDockIcon)
        #expect(!prefs.hideMenuBarIcon)
        #expect(!prefs.compactPopoverMode)
        #expect(prefs.showPowerModeInPopover)
        #expect(prefs.popoverWidgetOrder == [.powerFlow, .powerMode, .energyConsumers, .specifications])
        #expect(prefs.notifications == NotificationPreferences())
        #expect(prefs.onboardingCompleted == false)

        for key in AppPreferenceKey.allCases {
            #expect(defaults.object(forKey: key.rawValue) == nil, "\(key.rawValue) should be cleared")
        }

        // A fresh instance sees defaults again, not the pre-reset values.
        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.onboardingCompleted == false)
        #expect(reloaded.menuBarStyle == .batteryAndPercent)
        #expect(reloaded.notifications == NotificationPreferences())
    }

    // MARK: Invalid stored values

    @Test
    func invalidRawValuesFallBackToSafeDefaults() {
        let defaults = makeDefaults()
        defaults.set("not-a-style", forKey: AppPreferenceKey.menuBarStyle.rawValue)
        defaults.set("kelvin", forKey: AppPreferenceKey.temperatureUnit.rawValue)
        defaults.set("fr", forKey: AppPreferenceKey.language.rawValue)
        defaults.set("yes", forKey: AppPreferenceKey.preferHardwareCharge.rawValue)
        defaults.set(Data("not json".utf8), forKey: AppPreferenceKey.notifications.rawValue)
        defaults.set(12, forKey: AppPreferenceKey.onboardingCompleted.rawValue)

        let prefs = AppPreferences(defaults: defaults)

        #expect(prefs.menuBarStyle == .batteryAndPercent)
        #expect(prefs.temperatureUnit == .celsius)
        #expect(prefs.language == .system)
        #expect(prefs.preferHardwareCharge == false)
        #expect(prefs.showPowerFlowInPopover == true)
        #expect(!prefs.showDockIcon)
        #expect(!prefs.hideMenuBarIcon)
        #expect(!prefs.compactPopoverMode)
        #expect(prefs.showPowerModeInPopover)
        #expect(prefs.popoverWidgetOrder == [.powerFlow, .powerMode, .energyConsumers, .specifications])
        #expect(prefs.notifications == NotificationPreferences())
        #expect(prefs.onboardingCompleted == false)
    }

    @Test
    func partialStoredNotificationsDecodeWithDefaultsForMissingFields() throws {
        let defaults = makeDefaults()
        // Only one field stored: the decoder must fill the rest from defaults.
        defaults.set(Data(#"{"enabled":false}"#.utf8), forKey: AppPreferenceKey.notifications.rawValue)

        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.notifications.enabled == false)
        #expect(prefs.notifications.onTopUpComplete == true)
        #expect(prefs.notifications.onDaemonDisconnect == true)
        #expect(prefs.notifications.onSchedule == false)
    }

    // MARK: TemperatureUnit

    @Test
    func temperatureFormattingInBothUnits() {
        #expect(TemperatureUnit.celsius.format(31.5) == "31.5 °C")
        #expect(TemperatureUnit.fahrenheit.format(31.5) == "88.7 °F")
        #expect(TemperatureUnit.fahrenheit.format(0) == "32.0 °F")
        #expect(TemperatureUnit.celsius.format(0) == "0.0 °C")
        #expect(TemperatureUnit.fahrenheit.value(fromCelsius: 100) == 212)
        #expect(TemperatureUnit.celsius.title == "°C")
        #expect(TemperatureUnit.fahrenheit.title == "°F")
        #expect(TemperatureUnit.allCases.count == 2)
    }

    // MARK: AppLanguage

    @Test
    func explicitLanguagePreferencesResolveDeterministically() {
        #expect(AppLanguage.english.resolvedIsChinese == false)
        #expect(AppLanguage.simplifiedChinese.resolvedIsChinese == true)
        #expect(AppLanguage.english.resolved == .english)
        #expect(AppLanguage.simplifiedChinese.resolved == .simplifiedChinese)
        #expect(AppLanguage.system.resolved == (AppLanguage.system.resolvedIsChinese
            ? .simplifiedChinese : .english))
    }

    @Test
    func rawValuesAreStableForPersistence() {
        #expect(AppLanguage.system.rawValue == "system")
        #expect(AppLanguage.english.rawValue == "en")
        #expect(AppLanguage.simplifiedChinese.rawValue == "zh-CN")
        #expect(MenuBarIconStyle.allCases.map(\.title) == [
            "Battery + %", "Battery Icon", "Percentage Only", "Progress Ring", "Live Power (W)",
            "% + Live Power", "Ring + %",
        ])
        #expect(PopoverLayoutPreset.allCases.map(\.rawValue) == ["minimalist", "standard", "powerUser"])
    }

    // MARK: BrimL10n

    @Test
    func localizationReturnsEnglishAndChinese() {
        let english = BrimL10n(language: .english)
        let chinese = BrimL10n(language: .simplifiedChinese)

        #expect(english.isChinese == false)
        #expect(chinese.isChinese == true)

        #expect(english.t("Retry", "重试") == "Retry")
        #expect(chinese.t("Retry", "重试") == "重试")

        #expect(english.actions.retry == "Retry")
        #expect(chinese.actions.retry == "重试")
        #expect(english.status.charging == "Charging")
        #expect(chinese.status.charging == "充电中")
        #expect(english.settings.resetToDefaults == "Reset to Defaults")
        #expect(chinese.settings.resetToDefaults == "恢复默认设置")
        #expect(english.onboarding.stepWelcomeTitle == "Welcome to Brim")
        #expect(chinese.onboarding.stepWelcomeTitle == "欢迎使用 Brim")
        #expect(english.dashboard.chargeLimit == "Charge Limit")
        #expect(chinese.dashboard.chargeLimit == "充电上限")
        #expect(english.errors.daemonNotRunning.hasPrefix("The Brim daemon"))
        #expect(chinese.errors.daemonNotRunning == "Brim 守护进程未运行，或套接字文件缺失。")
    }

    @Test
    func localizationNeverFallsBackToEmptyStrings() {
        for chinese in [true, false] {
            let l10n = BrimL10n(isChinese: chinese)
            let strings = [
                l10n.actions.retry, l10n.actions.cancel, l10n.status.charging, l10n.status.onBattery,
                l10n.sections.general, l10n.errors.unknown, l10n.onboarding.stepDoneBody,
                l10n.dashboard.energy, l10n.settings.language,
            ]
            #expect(strings.allSatisfy { !$0.isEmpty })
            #expect(l10n.t("", "") == "")
            #expect(l10n.t("Only", "") == (chinese ? "Only" : "Only"))
        }
    }

    @Test
    func localizationCoversEveryStatusModeAndMenuBarStyle() {
        let english = BrimL10n(language: .english)
        let chinese = BrimL10n(language: .simplifiedChinese)

        for mode in [BrimStatusMode.calibrating, .heatProtection, .topUp, .autoDischarging,
                     .discharging, .charging, .sailing, .holding, .onBattery, .disabled, .unknown] {
            #expect(english.status.mode(mode) != chinese.status.mode(mode))
            #expect(!english.status.mode(mode).isEmpty)
        }

        for style in MenuBarIconStyle.allCases {
            #expect(english.settings.menuBarStyleLabel(style) == style.title)
            #expect(!chinese.settings.menuBarStyleLabel(style).isEmpty)
        }

        for unit in TemperatureUnit.allCases {
            #expect(!chinese.settings.temperatureUnitLabel(unit).isEmpty)
        }

        for language in AppLanguage.allCases {
            #expect(!english.settings.languageLabel(language).isEmpty)
            #expect(!chinese.settings.languageLabel(language).isEmpty)
        }
    }

    @Test
    func localizationFollowsPreferenceLanguage() {
        let prefs = AppPreferences(defaults: makeDefaults())
        prefs.language = .simplifiedChinese
        #expect(prefs.strings.isChinese)
        #expect(prefs.strings.actions.retry == "重试")

        prefs.language = .english
        #expect(prefs.strings.isChinese == false)
        #expect(prefs.strings.actions.retry == "Retry")
    }

    @Test
    func systemLanguageUsesFirstSupportedPreference() {
        #expect(AppLanguage.system.resolve(preferredLanguages: ["fr-FR", "zh-Hans-CN", "en-GB"]) == .simplifiedChinese)
        #expect(AppLanguage.system.resolve(preferredLanguages: ["ja-JP", "en-GB", "zh-Hant"]) == .english)
        #expect(AppLanguage.system.resolve(preferredLanguages: ["fr-FR", "ja-JP"]) == .english)
        #expect(AppLanguage.system.resolve(preferredLanguages: []) == .english)
        #expect(AppLanguage.english.resolve(preferredLanguages: ["zh-CN"]) == .english)
        #expect(AppLanguage.simplifiedChinese.resolve(preferredLanguages: ["en"]) == .simplifiedChinese)
    }

    @Test
    func localizedErrorSummariesKeepTechnicalDetailsSeparate() {
        let chinese = BrimL10n(language: .simplifiedChinese)
        let error = DaemonConnectionError.httpError(statusCode: 503, message: "service unavailable")
        #expect(chinese.errors.summary(error) == "守护进程拒绝了请求（HTTP 503）。")
        #expect(chinese.errors.describe(error) == "service unavailable")
    }

    @Test
    func l10nErrorDescriptionUsesLocalizedCopy() {
        let chinese = BrimL10n(language: .simplifiedChinese)
        #expect(chinese.errors.describe(.daemonNotRunning) == chinese.errors.daemonNotRunning)
        #expect(chinese.errors.describe(.permissionDenied) == chinese.errors.permissionDenied)
        #expect(chinese.errors.describe(.transportError("boom")) == "boom")
        #expect(chinese.errors.describe(.httpError(statusCode: 500, message: "nope")) == "nope")

        let english = BrimL10n(language: .english)
        #expect(english.errors.describe(.decodingError("x")) == english.errors.decodingFailed)
    }
}
