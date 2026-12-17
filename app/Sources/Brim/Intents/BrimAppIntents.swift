import AppIntents
import BrimCore
import Foundation

// MARK: - Shared support

/// Error surfaced to Shortcuts, Siri and Spotlight when an action cannot be completed.
struct BrimIntentError: LocalizedError, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

/// Shared plumbing for every Brim shortcut action.
///
/// Intents never touch `BrimStore`: each one talks to a freshly created ``DaemonClient`` which
/// resolves the socket exactly like the app does (`BRIM_SOCKET_PATH`, else `/var/run/brim.sock`).
/// That keeps the actions working while the popover is closed or the menu bar app is starting up.
enum BrimIntentSupport {
    /// A client bound to the daemon socket the current environment points at.
    static var client: DaemonClient { DaemonClient() }

    /// Strings for the user's configured language, read without touching the main actor.
    static var strings: BrimL10n {
        let stored = UserDefaults.standard.string(forKey: AppPreferenceKey.language.rawValue)
        return BrimL10n(language: stored.flatMap(AppLanguage.init(rawValue:)) ?? .system)
    }

    /// Turns any thrown error into the message an intent should show.
    static func message(for error: any Error, strings: BrimL10n, fallback: String) -> String {
        if let connectionError = error as? DaemonConnectionError {
            return strings.errors.summary(connectionError)
        }
        return fallback
    }

    /// `IntentDialog` does not accept a runtime `String` directly, so build one from a literal.
    static func dialog(_ message: String) -> IntentDialog {
        IntentDialog(stringLiteral: message)
    }

    static func dialog(_ message: String, systemImage: String) -> IntentDialog {
        if #available(macOS 14.2, *) {
            return IntentDialog(full: LocalizedStringResource(stringLiteral: message),
                                systemImageName: systemImage)
        }
        return dialog(message)
    }
}

// MARK: - App enums

/// The MagSafe LED modes Brim can enforce.
enum MagSafeLEDAppEnum: String, AppEnum {
    case enabled
    case alwaysOff = "always-off"
    case disabled

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "MagSafe LED")
    }

    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .enabled: DisplayRepresentation(title: "Enabled", subtitle: "Match the charge state"),
            .alwaysOff: DisplayRepresentation(title: "Always Off", subtitle: "Keep the LED dark"),
            .disabled: DisplayRepresentation(title: "Disabled", subtitle: "Let macOS decide"),
        ]
    }

    func label(_ strings: BrimL10n) -> String {
        switch self {
        case .enabled: strings.t("enabled", "已启用")
        case .alwaysOff: strings.t("always off", "常闭")
        case .disabled: strings.t("disabled", "已停用")
        }
    }
}

/// Which power sources a Low Power Mode change applies to.
enum LowPowerScopeAppEnum: String, AppEnum {
    case all
    case battery
    case ac

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Low Power Scope")
    }

    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .all: DisplayRepresentation(title: "All Power Sources"),
            .battery: DisplayRepresentation(title: "Battery Only"),
            .ac: DisplayRepresentation(title: "Power Adapter Only"),
        ]
    }

    func label(_ strings: BrimL10n) -> String {
        switch self {
        case .all: strings.t("all power sources", "所有电源")
        case .battery: strings.t("battery power", "电池供电")
        case .ac: strings.t("the power adapter", "电源适配器")
        }
    }
}

// MARK: - Charge limit

/// Sets the charge limit the daemon maintains.
struct SetChargeLimitIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Charge Limit"
    static let description = IntentDescription(
        "Set the charge limit Brim maintains for this Mac.",
        categoryName: "Charging",
        searchKeywords: ["charge", "limit", "battery", "brim"]
    )

    @Parameter(title: "Charge Limit (%)", inclusiveRange: (10, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set charge limit to \(\.$limit)%")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        let confirmation = strings.t("Charge limit set to \(limit)%.", "已将充电上限设为 \(limit)%。")
        do {
            _ = try await BrimIntentSupport.client.setLimit(limit)
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.chargeLimitFailed))
        }
        return .result(dialog: BrimIntentSupport.dialog(
            confirmation, systemImage: "battery.75percent"
        ))
    }
}

// MARK: - One-time charge

/// Charges to 100% once, then returns to the configured limit.
struct StartTopUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Top Up Battery"
    static let description = IntentDescription(
        "Charge the battery to 100% once, then return to the configured limit.",
        categoryName: "Charging",
        searchKeywords: ["top up", "charge", "full", "100"]
    )

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.chargeOnceToFull()
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.topUpFailed))
        }
        return .result(dialog: BrimIntentSupport.dialog(
            strings.t("Topping up to 100%.", "正在单次充满至 100%。"), systemImage: "arrow.up.circle.fill"
        ))
    }
}

/// Cancels an active one-time charge.
struct CancelTopUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Cancel Top Up"
    static let description = IntentDescription(
        "Cancel an active one-time charge and return to the configured limit.",
        categoryName: "Charging",
        searchKeywords: ["cancel", "top up", "stop", "charge"]
    )

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.cancelChargeOnce()
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.topUpFailed))
        }
        return .result(dialog: BrimIntentSupport.dialog(
            strings.t("One-time charge canceled.", "已取消单次充满。"),
            systemImage: "xmark.circle"
        ))
    }
}

// MARK: - Discharge

/// Runs the Mac from battery power while the adapter stays connected.
struct SetDischargeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Discharge"
    static let description = IntentDescription(
        "Run on battery power while the power adapter stays connected.",
        categoryName: "Charging",
        searchKeywords: ["discharge", "battery", "adapter", "drain"]
    )

    @Parameter(title: "Discharge on Battery")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn discharge \(\.$enabled)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.setAdapter(enabled: !enabled)
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.actionFailed))
        }
        let message = enabled
            ? strings.t("Running on battery power.", "已切换到电池供电。")
            : strings.t("Adapter power restored.", "已恢复电源适配器供电。")
        return .result(dialog: BrimIntentSupport.dialog(
            message, systemImage: enabled ? "arrow.down.circle.fill" : "powerplug.fill"
        ))
    }
}

// MARK: - Sailing range

/// Sets how far below the charge limit the battery may drift before charging resumes.
struct SetSailingDeltaIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Sailing Range"
    static let description = IntentDescription(
        "Set how far below the charge limit the battery may fall before Brim recharges.",
        categoryName: "Charging",
        searchKeywords: ["sailing", "delta", "hysteresis", "range"]
    )

    @Parameter(title: "Sailing Range (%)", inclusiveRange: (0, 50))
    var delta: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set sailing range to \(\.$delta)%")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.setLowerLimitDelta(delta)
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.chargeLimitFailed))
        }
        return .result(dialog: BrimIntentSupport.dialog(
            strings.t("Sailing range set to \(delta)%.", "已将巡航区间设为 \(delta)%。"),
            systemImage: "wind"
        ))
    }
}

// MARK: - MagSafe LED

/// Controls the MagSafe indicator light.
struct SetMagSafeLEDIntent: AppIntent {
    static let title: LocalizedStringResource = "Set MagSafe LED"
    static let description = IntentDescription(
        "Control the MagSafe indicator light.",
        categoryName: "Hardware",
        searchKeywords: ["magsafe", "led", "light", "indicator"]
    )

    @Parameter(title: "MagSafe LED")
    var mode: MagSafeLEDAppEnum

    static var parameterSummary: some ParameterSummary {
        Summary("Set MagSafe LED to \(\.$mode)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.setMagSafeLED(mode: mode.rawValue)
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.actionFailed))
        }
        return .result(dialog: BrimIntentSupport.dialog(
            strings.t("MagSafe LED: \(mode.label(strings)).", "MagSafe 指示灯：\(mode.label(strings))。"),
            systemImage: "light.max"
        ))
    }
}

// MARK: - Low Power Mode

/// Enables or disables Low Power Mode for a chosen set of power sources.
struct SetLowPowerModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Low Power Mode"
    static let description = IntentDescription(
        "Enable or disable Low Power Mode on battery, on the adapter, or on both.",
        categoryName: "Energy",
        searchKeywords: ["low power", "energy", "battery", "adapter"]
    )

    @Parameter(title: "Low Power Mode")
    var enabled: Bool

    @Parameter(title: "Applies To", default: .all)
    var scope: LowPowerScopeAppEnum

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Low Power Mode \(\.$enabled) on \(\.$scope)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.setLowPowerMode(scope: scope.rawValue, enabled: enabled)
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.actionFailed))
        }
        let message = enabled
            ? strings.t("Low Power Mode enabled on \(scope.label(strings)).",
                        "已对\(scope.label(strings))开启低电量模式。")
            : strings.t("Low Power Mode disabled on \(scope.label(strings)).",
                        "已对\(scope.label(strings))关闭低电量模式。")
        return .result(dialog: BrimIntentSupport.dialog(
            message, systemImage: enabled ? "bolt.slash.fill" : "bolt.fill"
        ))
    }
}

// MARK: - Heat protection

/// Enables or disables the battery heat guard, optionally with a custom threshold.
struct SetHeatProtectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Heat Protection"
    static let description = IntentDescription(
        "Pause charging when the battery gets too hot.",
        categoryName: "Safety",
        searchKeywords: ["heat", "temperature", "protection", "thermal"]
    )

    @Parameter(title: "Heat Protection")
    var enabled: Bool

    @Parameter(title: "Threshold (°C)", controlStyle: .field, inclusiveRange: (20.0, 120.0))
    var thresholdC: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Turn heat protection \(\.$enabled) at \(\.$thresholdC)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.setHeatProtection(
                enabled: enabled, thresholdC: thresholdC
            )
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.actionFailed))
        }
        let message: String
        if enabled {
            if let thresholdC {
                message = strings.t("Heat protection on above \(thresholdC) °C.",
                                    "电池温度超过 \(thresholdC) °C 时启动高温保护。")
            } else {
                message = strings.t("Heat protection enabled.", "已开启高温保护。")
            }
        } else {
            message = strings.t("Heat protection disabled.", "已关闭高温保护。")
        }
        return .result(dialog: BrimIntentSupport.dialog(
            message, systemImage: enabled ? "thermometer.high" : "thermometer.medium"
        ))
    }
}

// MARK: - Battery status

/// A stable, shortcut-friendly view of the daemon telemetry.
struct BatteryStatusPayload: Encodable, Sendable {
    let chargePercent: Int?
    let rawChargePercent: Double?
    let upperLimit: Int?
    let statusMode: String?
    private let native: Bool
    let temperatureC: Double?
    let acPowerW: Double?
    let systemPowerW: Double?
    let batteryPowerW: Double?
    let healthPercent: Int?
    let cycleCount: Int?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case chargePercent
        case rawChargePercent
        case upperLimit
        case statusMode
        case temperatureC
        case acPowerW
        case systemPowerW
        case batteryPowerW
        case healthPercent
        case cycleCount
    }

    /// Writes explicit `null` for unknown values so consumers always see the same keys.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try write(chargePercent, to: &container, forKey: .chargePercent)
        try write(rawChargePercent, to: &container, forKey: .rawChargePercent)
        try write(upperLimit, to: &container, forKey: .upperLimit)
        try write(statusMode, to: &container, forKey: .statusMode)
        try write(temperatureC, to: &container, forKey: .temperatureC)
        try write(acPowerW, to: &container, forKey: .acPowerW)
        try write(systemPowerW, to: &container, forKey: .systemPowerW)
        try write(batteryPowerW, to: &container, forKey: .batteryPowerW)
        try write(healthPercent, to: &container, forKey: .healthPercent)
        try write(cycleCount, to: &container, forKey: .cycleCount)
    }

    private func write<Value: Encodable>(
        _ value: Value?, to container: inout KeyedEncodingContainer<CodingKeys>, forKey key: CodingKeys
    ) throws {
        if let value {
            try container.encode(value, forKey: key)
        } else {
            try container.encodeNil(forKey: key)
        }
    }

    init(snapshot: TelemetrySnapshot) {
        let power = snapshot.power
        chargePercent = snapshot.state?.currentCharge ?? power?.battery.systemChargePercent
        rawChargePercent = power?.battery.rawChargePercent
        upperLimit = snapshot.state?.upperLimit
        native = snapshot.state?.chargeControlMode == .native
        statusMode = snapshot.state?.statusMode?.rawValue
        temperatureC = snapshot.state?.batteryTemperatureC ?? power?.battery.temperatureC
        acPowerW = power?.calculations.acPower
        systemPowerW = power?.calculations.systemPower
        batteryPowerW = power?.calculations.batteryPower
        healthPercent = power?.calculations.healthByMaxCapacity
        cycleCount = power?.battery.cycleCount
    }

    /// One-line summary shown by Siri, Spotlight and the Shortcuts editor.
    func dialog(strings: BrimL10n) -> String {
        var parts: [String] = []
        if let chargePercent {
            parts.append(strings.t("\(chargePercent)% battery", "电池 \(chargePercent)%"))
        } else {
            parts.append(strings.t("Battery status unavailable", "电池状态不可用"))
        }
        if let statusMode, let mode = BrimStatusMode(rawValue: statusMode) {
            parts.append(strings.statusTitle(mode, native: native))
        }
        if let temperatureC {
            parts.append(String(format: "%.1f °C", temperatureC))
        }
        if let upperLimit {
            parts.append(strings.t("limit \(upperLimit)%", "上限 \(upperLimit)%"))
        }
        if let healthPercent {
            parts.append(strings.t("health \(healthPercent)%", "健康度 \(healthPercent)%"))
        }
        if let cycleCount {
            parts.append(strings.t("\(cycleCount) cycles", "\(cycleCount) 次循环"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Returns the current telemetry as JSON plus a short spoken summary.
struct GetBatteryStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Battery Status"
    static let description: IntentDescription? = IntentDescription(
        "Read the current charge, limits, power draw, temperature and battery health.",
        categoryName: "Status",
        searchKeywords: ["battery", "status", "charge", "health", "temperature"],
        resultValueName: "Battery Status JSON"
    )

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        let snapshot: TelemetrySnapshot
        do {
            snapshot = try await BrimIntentSupport.client.fetchTelemetry()
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.actionFailed))
        }

        let payload = BatteryStatusPayload(snapshot: snapshot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let json: String
        do {
            json = String(decoding: try encoder.encode(payload), as: UTF8.self)
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                                                            fallback: strings.errors.decodingFailed))
        }

        return .result(value: json, dialog: BrimIntentSupport.dialog(
            payload.dialog(strings: strings), systemImage: "battery.75percent"
        ))
    }
}

// MARK: - Shortcuts

/// Registers Brim's headline actions with the Shortcuts app, Siri and Spotlight.
struct ReadyByIntent: AppIntent {
    static let title: LocalizedStringResource = "Ready By"
    @Parameter(title: "Departure") var deadline: Date
    @Parameter(title: "Target (85, 90, 95, 100)", default: 100) var target: Int

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        guard [85, 90, 95, 100].contains(target) else {
            throw BrimIntentError(strings.t("Choose 85, 90, 95 or 100.", "请选择 85、90、95 或 100。"))
        }
        do {
            let client = BrimIntentSupport.client
            _ = try await client.smart(.init("ready", date: deadline, target: target))
            let state = try await client.fetchTelemetry().state
            return .result(dialog: BrimIntentSupport.dialog(Self.confirmation(target: target,
                start: state?.smart?.plan?.startDate, plugged: state?.pluggedIn, strings: strings)))
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                fallback: strings.t("Could not schedule charging.", "无法预约充电。")))
        }
    }

    static func confirmation(target: Int, start: Date?, plugged: Bool?, strings: BrimL10n, now: Date = .now) -> String {
        guard let start, start > now else {
            return plugged == false ? strings.t("Charging will start when plugged in.", "接入电源后启动。")
                : strings.t("Charging will start shortly.", "即将启动。")
        }
        let minutes = Int(ceil(start.timeIntervalSince(now) / 60))
        return strings.t("Scheduled for \(target)%. Estimated start in \(minutes) minutes.",
                         "已预约充至 \(target)%，预计 \(minutes) 分钟后启动。")
    }
}

struct CancelReadyByIntent: AppIntent {
    static let title: LocalizedStringResource = "Cancel Ready By"
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let strings = BrimIntentSupport.strings
        do {
            _ = try await BrimIntentSupport.client.smart(.init("cancel"))
        } catch {
            throw BrimIntentError(BrimIntentSupport.message(for: error, strings: strings,
                fallback: strings.t("Could not cancel charging.", "无法取消充电预约。")))
        }
        return .result(dialog: BrimIntentSupport.dialog(BrimIntentSupport.strings.t(
            "No pending Ready By plan.", "已清除待启动的充电预约。")))
    }
}

struct BrimShortcutsProvider: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .teal }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ReadyByIntent(), phrases: ["Schedule a top-up with \(.applicationName)"],
                    shortTitle: "Ready By", systemImageName: "clock")
        AppShortcut(intent: CancelReadyByIntent(), phrases: ["Cancel departure charging with \(.applicationName)"],
                    shortTitle: "Cancel Ready By", systemImageName: "clock.badge.xmark")
        AppShortcut(
            intent: SetChargeLimitIntent(),
            phrases: [
                "Set \(.applicationName) charge limit",
                "Set \(.applicationName) charge limit to \(\.$limit) percent",
                "Change \(.applicationName) battery limit",
            ],
            shortTitle: "Set Charge Limit",
            systemImageName: "battery.75percent"
        )
        AppShortcut(
            intent: StartTopUpIntent(),
            phrases: [
                "Top up my battery with \(.applicationName)",
                "Charge my battery to full with \(.applicationName)",
            ],
            shortTitle: "Top Up Battery",
            systemImageName: "arrow.up.circle.fill"
        )
        AppShortcut(
            intent: SetDischargeIntent(),
            phrases: [
                "Toggle discharge with \(.applicationName)",
                "Run on battery with \(.applicationName)",
            ],
            shortTitle: "Toggle Discharge",
            systemImageName: "arrow.down.circle.fill"
        )
        AppShortcut(
            intent: GetBatteryStatusIntent(),
            phrases: [
                "Get battery status from \(.applicationName)",
                "How is my battery in \(.applicationName)",
            ],
            shortTitle: "Battery Status",
            systemImageName: "bolt.horizontal.circle"
        )
    }
}
