import Foundation
import Observation

// MARK: - Menu bar presentation

public enum MenuBarIconStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case batteryAndPercent
    case batteryOnly
    case percentOnly
    case ring
    case livePower
    case percentAndPower
    case ringWithPercent

    public var id: String { rawValue }

    /// Plain English title. Localized titles live in ``BrimText`` (`MenuBarIconStyle.label`).
    public var title: String {
        switch self {
        case .batteryAndPercent: "Battery + %"
        case .batteryOnly: "Battery Icon"
        case .percentOnly: "Percentage Only"
        case .ring: "Progress Ring"
        case .livePower: "Live Power (W)"
        case .percentAndPower: "% + Live Power"
        case .ringWithPercent: "Ring + %"
        }
    }
}

// MARK: - Popover layout presets

/// Three free layout presets for the menu bar popover, replacing the old compact/regular toggle.
public enum PopoverLayoutPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case minimalist
    case standard
    case powerUser

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .minimalist: "Minimalist"
        case .standard: "Standard"
        case .powerUser: "Power User"
        }
    }

    /// Localized label, used by the popover header menu and Settings.
    public func label(_ strings: BrimL10n) -> String {
        switch self {
        case .minimalist: strings.t("Minimalist", "极简模式")
        case .standard: strings.t("Standard", "护机标准")
        case .powerUser: strings.t("Power User", "全能监控")
        }
    }

    public var symbol: String {
        switch self {
        case .minimalist: "rectangle.compress.vertical"
        case .standard: "rectangle.split.1x2"
        case .powerUser: "rectangle.expand.vertical"
        }
    }

    public var showsPowerFlow: Bool { self != .minimalist }
    public var showsExtendedWidgets: Bool { self == .powerUser }
}

public enum PopoverWidgetID: String, Codable, Sendable, CaseIterable, Identifiable {
    case powerFlow, powerMode, energyConsumers, specifications

    public var id: String { rawValue }
}

// MARK: - Temperature

public enum TemperatureUnit: String, Codable, Sendable, CaseIterable, Identifiable {
    case celsius
    case fahrenheit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    public var symbol: String { title }

    public func value(fromCelsius celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9 / 5 + 32
        }
    }

    /// Formats a Celsius reading in this unit, e.g. `"31.5 °C"` or `"88.7 °F"`.
    public func format(_ celsius: Double) -> String {
        let value = value(fromCelsius: celsius)
        return String(format: "%.1f", value) + " " + title
    }
}

// MARK: - Language

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-CN"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "System"
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    public var resolvedIsChinese: Bool { resolved == .simplifiedChinese }

    /// The first supported language in the user's macOS language order, or English.
    public var resolved: AppLanguage { resolve(preferredLanguages: Locale.preferredLanguages) }

    func resolve(preferredLanguages: [String]) -> AppLanguage {
        guard self == .system else { return self }
        for identifier in preferredLanguages {
            switch Locale.Language(identifier: identifier).languageCode?.identifier {
            case "zh": return .simplifiedChinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
}

// MARK: - Notifications

public struct NotificationPreferences: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var onTopUpComplete: Bool
    public var onHeatProtection: Bool
    public var onCalibration: Bool
    public var onSchedule: Bool
    public var onDaemonDisconnect: Bool

    public init(enabled: Bool = true, onTopUpComplete: Bool = true, onHeatProtection: Bool = true,
                onCalibration: Bool = true, onSchedule: Bool = false,
                onDaemonDisconnect: Bool = true) {
        self.enabled = enabled
        self.onTopUpComplete = onTopUpComplete
        self.onHeatProtection = onHeatProtection
        self.onCalibration = onCalibration
        self.onSchedule = onSchedule
        self.onDaemonDisconnect = onDaemonDisconnect
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, onTopUpComplete, onHeatProtection, onCalibration, onSchedule
        case onDaemonDisconnect
    }

    /// Tolerant decoding: keys written by older builds keep their default value instead of
    /// invalidating the whole stored blob.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = NotificationPreferences()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        onTopUpComplete = try container.decodeIfPresent(Bool.self, forKey: .onTopUpComplete)
            ?? defaults.onTopUpComplete
        onHeatProtection = try container.decodeIfPresent(Bool.self, forKey: .onHeatProtection)
            ?? defaults.onHeatProtection
        onCalibration = try container.decodeIfPresent(Bool.self, forKey: .onCalibration)
            ?? defaults.onCalibration
        onSchedule = try container.decodeIfPresent(Bool.self, forKey: .onSchedule)
            ?? defaults.onSchedule
        onDaemonDisconnect = try container.decodeIfPresent(Bool.self, forKey: .onDaemonDisconnect)
            ?? defaults.onDaemonDisconnect
    }
}

// MARK: - User defaults keys

/// Every key Brim writes for user preferences, prefixed with `dev.brim.pref.`
/// so tests and the app can use an isolated defaults suite.
public enum AppPreferenceKey: String, CaseIterable, Sendable {
    static let prefix = "dev.brim.pref."

    case menuBarStyle = "dev.brim.pref.menuBarStyle"
    case temperatureUnit = "dev.brim.pref.temperatureUnit"
    case language = "dev.brim.pref.language"
    case preferHardwareCharge = "dev.brim.pref.preferHardwareCharge"
    case showPowerFlowInPopover = "dev.brim.pref.showPowerFlowInPopover"
    case showEnergySectionInPopover = "dev.brim.pref.showEnergySectionInPopover"
    case showMetricsFooterInPopover = "dev.brim.pref.showMetricsFooterInPopover"
    case showDockIcon = "dev.brim.pref.showDockIcon"
    case hideMenuBarIcon = "dev.brim.pref.hideMenuBarIcon"
    case popoverLayoutPreset = "dev.brim.pref.popoverLayoutPreset"
    case compactPopoverMode = "dev.brim.pref.compactPopoverMode"
    case showPowerModeInPopover = "dev.brim.pref.showPowerModeInPopover"
    case popoverWidgetOrder = "dev.brim.pref.popoverWidgetOrder"
    case departures = "dev.brim.pref.departures"
    case dismissedDepartures = "dev.brim.pref.dismissedDepartures"
    case keywords = "dev.brim.pref.keywords"
    case hours = "dev.brim.pref.hours"
    case peripherals = "dev.brim.pref.peripherals"
    case peripheralThreshold = "dev.brim.pref.peripheralThreshold"
    case notifications = "dev.brim.pref.notifications"
    case onboardingCompleted = "dev.brim.pref.onboardingCompleted"
}

// MARK: - Preferences store

@MainActor
@Observable
public final class AppPreferences {
    public static let keyPrefix = AppPreferenceKey.prefix

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isResetting = false

    public var menuBarStyle: MenuBarIconStyle {
        didSet {
            guard menuBarStyle != oldValue else { return }
            store(menuBarStyle.rawValue, for: .menuBarStyle)
        }
    }

    public var temperatureUnit: TemperatureUnit {
        didSet {
            guard temperatureUnit != oldValue else { return }
            store(temperatureUnit.rawValue, for: .temperatureUnit)
        }
    }

    private var systemLanguage = AppLanguage.system.resolved

    public var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            store(language.rawValue, for: .language)
        }
    }

    public var preferHardwareCharge: Bool {
        didSet {
            guard preferHardwareCharge != oldValue else { return }
            store(preferHardwareCharge, for: .preferHardwareCharge)
        }
    }

    public var showPowerFlowInPopover: Bool {
        didSet {
            guard showPowerFlowInPopover != oldValue else { return }
            store(showPowerFlowInPopover, for: .showPowerFlowInPopover)
        }
    }

    public var showEnergySectionInPopover: Bool {
        didSet {
            guard showEnergySectionInPopover != oldValue else { return }
            store(showEnergySectionInPopover, for: .showEnergySectionInPopover)
        }
    }

    public var showMetricsFooterInPopover: Bool {
        didSet {
            guard showMetricsFooterInPopover != oldValue else { return }
            store(showMetricsFooterInPopover, for: .showMetricsFooterInPopover)
        }
    }

    public var showDockIcon: Bool {
        didSet {
            guard showDockIcon != oldValue else { return }
            store(showDockIcon, for: .showDockIcon)
        }
    }

    public var hideMenuBarIcon: Bool {
        didSet {
            guard hideMenuBarIcon != oldValue else { return }
            store(hideMenuBarIcon, for: .hideMenuBarIcon)
        }
    }

    public var compactPopoverMode: Bool {
        didSet {
            guard compactPopoverMode != oldValue else { return }
            store(compactPopoverMode, for: .compactPopoverMode)
        }
    }

    /// The popover layout preset; `compactPopoverMode` is kept in sync for older builds.
    public var popoverLayoutPreset: PopoverLayoutPreset {
        didSet {
            guard popoverLayoutPreset != oldValue else { return }
            store(popoverLayoutPreset.rawValue, for: .popoverLayoutPreset)
            let compact = popoverLayoutPreset == .minimalist
            if compactPopoverMode != compact { compactPopoverMode = compact }
        }
    }

    public var showPowerModeInPopover: Bool {
        didSet {
            guard showPowerModeInPopover != oldValue else { return }
            store(showPowerModeInPopover, for: .showPowerModeInPopover)
        }
    }

    public var popoverWidgetOrder: [PopoverWidgetID] {
        didSet {
            guard popoverWidgetOrder != oldValue else { return }
            store(popoverWidgetOrder.map(\.rawValue), for: .popoverWidgetOrder)
        }
    }

    public var notifications: NotificationPreferences {
        didSet {
            guard notifications != oldValue, !isResetting else { return }
            guard let data = try? JSONEncoder().encode(notifications) else { return }
            defaults.set(data, forKey: AppPreferenceKey.notifications.rawValue)
        }
    }

    public var onboardingCompleted: Bool {
        didSet {
            guard onboardingCompleted != oldValue else { return }
            store(onboardingCompleted, for: .onboardingCompleted)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        menuBarStyle = Self.enumValue(from: defaults, for: .menuBarStyle, default: .batteryAndPercent)
        temperatureUnit = Self.enumValue(from: defaults, for: .temperatureUnit, default: .celsius)
        language = Self.enumValue(from: defaults, for: .language, default: .system)
        preferHardwareCharge = Self.boolValue(from: defaults, for: .preferHardwareCharge, default: false)
        showPowerFlowInPopover = Self.boolValue(
            from: defaults, for: .showPowerFlowInPopover, default: true)
        showEnergySectionInPopover = Self.boolValue(
            from: defaults, for: .showEnergySectionInPopover, default: true)
        showMetricsFooterInPopover = Self.boolValue(
            from: defaults, for: .showMetricsFooterInPopover, default: true)
        showDockIcon = Self.boolValue(from: defaults, for: .showDockIcon, default: false)
        hideMenuBarIcon = Self.boolValue(from: defaults, for: .hideMenuBarIcon, default: false)
        let legacyCompact = Self.boolValue(from: defaults, for: .compactPopoverMode, default: false)
        compactPopoverMode = legacyCompact
        popoverLayoutPreset = Self.enumValue(
            from: defaults, for: .popoverLayoutPreset,
            default: legacyCompact ? .minimalist : .standard)
        showPowerModeInPopover = Self.boolValue(from: defaults, for: .showPowerModeInPopover, default: true)
        popoverWidgetOrder = defaults.stringArray(forKey: AppPreferenceKey.popoverWidgetOrder.rawValue)?
            .compactMap(PopoverWidgetID.init(rawValue:)) ?? PopoverWidgetID.allCases
        notifications = Self.notificationsValue(from: defaults)
        onboardingCompleted = Self.boolValue(from: defaults, for: .onboardingCompleted, default: false)
    }

    /// Localization helper bound to the current language preference.
    public var strings: BrimL10n {
        BrimL10n(language: language, resolvedLanguage: language == .system ? systemLanguage : language)
    }

    public func refreshNotifications() {
        notifications = Self.notificationsValue(from: defaults)
    }

    public func refreshSystemLanguage() {
        let resolved = AppLanguage.system.resolved
        if systemLanguage != resolved { systemLanguage = resolved }
    }

    /// Restores every preference to its default value and removes stored keys.
    public func resetToDefaults() {
        isResetting = true
        menuBarStyle = .batteryAndPercent
        temperatureUnit = .celsius
        language = .system
        preferHardwareCharge = false
        showPowerFlowInPopover = true
        showEnergySectionInPopover = true
        showMetricsFooterInPopover = true
        showDockIcon = false
        hideMenuBarIcon = false
        compactPopoverMode = false
        popoverLayoutPreset = .standard
        showPowerModeInPopover = true
        popoverWidgetOrder = PopoverWidgetID.allCases
        notifications = NotificationPreferences()
        onboardingCompleted = false
        isResetting = false
        removeStoredKeys()
    }

    /// Removes only the keys Brim owns, leaving unrelated defaults untouched.
    public func removeStoredKeys() {
        for key in AppPreferenceKey.allCases {
            defaults.removeObject(forKey: key.rawValue)
        }
    }

    private func store(_ value: Any, for key: AppPreferenceKey) {
        guard !isResetting else { return }
        defaults.set(value, forKey: key.rawValue)
    }

    private static func enumValue<T: RawRepresentable>(
        from defaults: UserDefaults, for key: AppPreferenceKey, default fallback: T
    ) -> T where T.RawValue == String {
        guard let raw = defaults.string(forKey: key.rawValue), let value = T(rawValue: raw) else {
            return fallback
        }
        return value
    }

    private static func boolValue(
        from defaults: UserDefaults, for key: AppPreferenceKey, default fallback: Bool
    ) -> Bool {
        defaults.object(forKey: key.rawValue) as? Bool ?? fallback
    }

    private static func notificationsValue(from defaults: UserDefaults) -> NotificationPreferences {
        guard let data = defaults.data(forKey: AppPreferenceKey.notifications.rawValue),
              let decoded = try? JSONDecoder().decode(NotificationPreferences.self, from: data)
        else {
            return NotificationPreferences()
        }
        return decoded
    }
}
