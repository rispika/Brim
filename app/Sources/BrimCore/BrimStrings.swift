import Foundation

// MARK: - Localization helper

/// A tiny, dependency-free bilingual string table.
///
/// Brim ships exactly two languages, so instead of `.strings` catalogs every label is written
/// side by side and resolved at read time:
///
/// ```swift
/// let l = BrimL10n(language: preferences.language)
/// Text(l.actions.retry)            // "Retry" / "重试"
/// Text(l.t("Retry", "重试"))        // same label, ad hoc
/// ```
public struct BrimL10n: Sendable {
    public let language: AppLanguage
    public let isChinese: Bool

    public init(language: AppLanguage = .system) {
        self.init(language: language, resolvedLanguage: language.resolved)
    }

    init(language: AppLanguage, resolvedLanguage: AppLanguage) {
        self.language = language
        self.isChinese = resolvedLanguage == .simplifiedChinese
    }

    public init(isChinese: Bool) {
        self.language = isChinese ? .simplifiedChinese : .english
        self.isChinese = isChinese
    }

    /// Language for dates and other localized values, independent of the system region.
    public var locale: Locale { Locale(identifier: isChinese ? "zh-CN" : "en") }

    /// Picks the Chinese string for Chinese locales and the English string otherwise.
    public func t(_ en: String, _ zh: String) -> String {
        guard isChinese else { return en }
        return zh.isEmpty ? en : zh
    }

    public func statusTitle(_ mode: BrimStatusMode, native: Bool) -> String {
        if native && (mode == .holding || mode == .sailing) {
            return t("macOS Managed", "macOS 管理中")
        }
        return status.mode(mode)
    }

    /// Picks between two already-built values. Used where a view needs a `String`
    /// produced by a formatter rather than a literal pair.
    public func pick<T>(_ english: T, _ chinese: T) -> T {
        isChinese ? chinese : english
    }

    // MARK: Groups

    public var app: App { App(isChinese: isChinese) }
    public var status: Status { Status(isChinese: isChinese) }
    public var sections: Sections { Sections(isChinese: isChinese) }
    public var actions: Actions { Actions(isChinese: isChinese) }
    public var errors: Errors { Errors(isChinese: isChinese) }
    public var onboarding: Onboarding { Onboarding(isChinese: isChinese) }
    public var dashboard: Dashboard { Dashboard(isChinese: isChinese) }
    public var settings: Settings { Settings(isChinese: isChinese) }

    // MARK: App

    public struct App: Sendable {
        let isChinese: Bool

        public var name: String { "Brim" }
        public var tagline: String { pick("Battery care for macOS", "macOS 电池护理") }
        public var quit: String { pick("Quit Brim", "退出 Brim") }
        public var preferences: String { pick("Preferences…", "偏好设置…") }
        public var about: String { pick("About Brim", "关于 Brim") }
        public var version: String { pick("Version", "版本") }
        public var pinPanel: String { pick("Pin panel", "固定面板") }
        public var unpinPanel: String { pick("Unpin panel", "取消固定") }
        public var openPreferences: String { pick("Open preferences", "打开偏好设置") }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Status

    public struct Status: Sendable {
        let isChinese: Bool

        public var charging: String { pick("Charging", "充电中") }
        public var pluggedIn: String { pick("Plugged in", "已接通电源") }
        public var onBattery: String { pick("On battery", "使用电池") }
        public var powerSourceUnavailable: String { pick("Power source unavailable", "电源状态不可用") }
        public var holding: String { pick("On AC Power", "电源直供中") }
        public var sailing: String { pick("Sailing Mode", "巡航模式") }
        public var discharging: String { pick("Discharging", "电池放电") }
        public var topUp: String { pick("Top Up", "单次充满") }
        public var calibrating: String { pick("Calibrating", "校准中") }
        public var heatProtection: String { pick("Heat protection", "高温保护") }
        public var autoDischarging: String { pick("Auto discharging", "自动放电") }
        public var disabled: String { pick("Disabled", "已停用") }
        public var unknown: String { pick("Unknown", "未知") }

        public var connecting: String { pick("Connecting", "连接中") }
        public var connected: String { pick("Connected", "已连接") }
        public var daemonUnavailable: String { pick("Daemon unavailable", "守护进程不可用") }
        public var permissionDenied: String { pick("Permission denied", "权限被拒绝") }
        public var connectionError: String { pick("Connection error", "连接错误") }

        public var batteryStatusUnavailable: String {
            pick("Battery status is unavailable.", "电池状态不可用。")
        }

        /// Localized label for a daemon status mode.
        public func mode(_ mode: BrimStatusMode) -> String {
            switch mode {
            case .calibrating: calibrating
            case .heatProtection: heatProtection
            case .topUp: topUp
            case .autoDischarging: autoDischarging
            case .discharging: discharging
            case .charging: charging
            case .sailing: sailing
            case .holding: holding
            case .onBattery: onBattery
            case .disabled: disabled
            case .unknown: unknown
            }
        }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Dashboard

    public struct Dashboard: Sendable {
        let isChinese: Bool

        public var chargeLimit: String { pick("Charge Limit", "充电上限") }
        public var chargeControl: String { pick("Charge Control", "充电控制") }
        public var chargeControlUnavailable: String {
            pick("Charge control is unavailable on this Mac.", "此 Mac 不支持充电控制。")
        }
        public var powerFlow: String { pick("Power Flow", "功率流向") }
        public var acPower: String { pick("AC", "电源") }
        public var systemPower: String { pick("System", "系统") }
        public var batteryPower: String { pick("Battery", "电池") }
        public var history: String { pick("History", "历史") }
        public var energy: String { pick("Energy", "能耗") }
        public var energyConsumers: String { pick("Top Energy Users", "耗电大户") }
        public var schedules: String { pick("Schedules", "定时任务") }
        public var lowPowerMode: String { pick("Low Power Mode", "低电量模式") }
        public var temperature: String { pick("Battery Temperature", "电池温度") }
        public var health: String { pick("Battery Health", "电池健康") }
        public var cycleCount: String { pick("Cycle Count", "循环次数") }
        public var currentCharge: String { pick("Current Charge", "当前电量") }
        public var noData: String { pick("No data yet", "暂无数据") }
        public var loading: String { pick("Loading…", "加载中…") }

        public func batteryPercent(_ percent: Int) -> String {
            pick("\(percent) percent battery", "电池电量 \(percent)%")
        }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Sections

    public struct Sections: Sendable {
        let isChinese: Bool

        public var general: String { pick("General", "通用") }
        public var appearance: String { pick("Appearance", "外观") }
        public var menuBar: String { pick("Menu Bar", "菜单栏") }
        public var charging: String { pick("Charging", "充电") }
        public var notifications: String { pick("Notifications", "通知") }
        public var advanced: String { pick("Advanced", "高级") }
        public var about: String { pick("About", "关于") }

        // The six unified settings tabs.
        public var chargeControl: String { pick("Charge Control", "充电控制") }
        public var batteryProtection: String { pick("Battery Protection", "电池保护") }
        public var automation: String { pick("Automation & Calibration", "自动化与校准") }
        public var appearanceAndPopover: String { pick("Appearance & Popover", "外观与弹窗") }
        public var shortcuts: String { pick("Shortcuts", "快捷操作") }
        public var support: String { pick("General, Diagnostics & Support", "通用、诊断与支持 Brim") }

        public var legacyBackend: String { pick("Classic SMC", "经典 SMC 模式") }
        public var specifications: String { pick("Battery Details", "电池与电源详情") }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Settings

    public struct Settings: Sendable {
        let isChinese: Bool

        public var menuBarStyle: String { pick("Menu bar display", "菜单栏显示") }
        public var temperatureUnit: String { pick("Temperature unit", "温度单位") }
        public var language: String { pick("Language", "语言") }
        public var languageSystem: String { pick("Match system", "跟随系统") }
        public var preferHardwareCharge: String { pick("Prefer hardware charging", "优先使用硬件充电") }
        public var preferHardwareChargeDetail: String {
            pick("Use the charger's own limit when the Mac supports it.",
                 "在 Mac 支持时使用充电器自身的上限。")
        }
        public var showPowerFlow: String { pick("Show power flow", "显示功率流向") }
        public var showEnergySection: String { pick("Show energy section", "显示能耗部分") }
        public var showMetricsFooter: String { pick("Show metrics footer", "显示指标页脚") }
        public var onboardingCompleted: String { pick("Setup completed", "已完成初始设置") }
        public var resetToDefaults: String { pick("Reset to Defaults", "恢复默认设置") }
        public var resetConfirmation: String {
            pick("Reset all preferences to their default values?",
                 "要将所有偏好设置恢复为默认值吗？")
        }

        public var notificationsEnabled: String { pick("Enable notifications", "启用通知") }
        public var notifyTopUpComplete: String { pick("Top-up complete", "单次充满完成") }
        public var notifyHeatProtection: String { pick("Heat protection", "高温保护") }
        public var notifyCalibration: String { pick("Calibration updates", "校准进度") }
        public var notifySchedule: String { pick("Scheduled actions", "定时任务") }
        public var notifyDaemonDisconnect: String { pick("Daemon disconnects", "守护进程断开") }

        public func menuBarStyleLabel(_ style: MenuBarIconStyle) -> String {
            switch style {
            case .batteryAndPercent: pick("Battery + %", "电池 + 百分比")
            case .batteryOnly: pick("Battery Icon", "仅电池图标")
            case .percentOnly: pick("Percentage Only", "仅百分比数字")
            case .ring: pick("Progress Ring", "环形进度环")
            case .livePower: pick("Live Power (W)", "实时功率 (W)")
            case .percentAndPower: pick("% + Live Power", "电量% + 实时功率")
            case .ringWithPercent: pick("Ring + %", "环形刻度 + 百分比")
            }
        }

        public func temperatureUnitLabel(_ unit: TemperatureUnit) -> String {
            switch unit {
            case .celsius: pick("Celsius (°C)", "摄氏度 (°C)")
            case .fahrenheit: pick("Fahrenheit (°F)", "华氏度 (°F)")
            }
        }

        public func languageLabel(_ language: AppLanguage) -> String {
            switch language {
            case .system: languageSystem
            case .english: pick("English", "英语")
            case .simplifiedChinese: pick("Simplified Chinese", "简体中文")
            }
        }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Actions

    public struct Actions: Sendable {
        let isChinese: Bool

        public var retry: String { pick("Retry", "重试") }
        public var cancel: String { pick("Cancel", "取消") }
        public var confirm: String { pick("Confirm", "确认") }
        public var save: String { pick("Save", "保存") }
        public var done: String { pick("Done", "完成") }
        public var close: String { pick("Close", "关闭") }
        public var reset: String { pick("Reset", "重置") }
        public var topUpNow: String { pick("Top Up", "单次充满") }
        public var stopTopUp: String { pick("Stop Top Up", "取消单次充满") }
        public var startCalibration: String { pick("Start Calibration", "开始电池校准") }
        public var stopCalibration: String { pick("Stop Calibration", "停止校准") }
        public var discharge: String { pick("Discharge", "电池放电") }
        public var stopDischarge: String { pick("Stop Discharge", "停止放电") }
        public var enableLowPowerMode: String { pick("Enable Low Power Mode", "开启低电量模式") }
        public var disableLowPowerMode: String { pick("Disable Low Power Mode", "关闭低电量模式") }
        public var addSchedule: String { pick("Add Schedule", "添加定时任务") }
        public var continueLabel: String { pick("Continue", "继续") }
        public var back: String { pick("Back", "返回") }
        public var skip: String { pick("Skip", "跳过") }
        public var finish: String { pick("Finish", "完成") }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Errors

    public struct Errors: Sendable {
        let isChinese: Bool

        public var daemonNotRunning: String {
            pick("The Brim daemon is not running or its socket is missing.",
                 "Brim 守护进程未运行，或套接字文件缺失。")
        }
        public var permissionDenied: String {
            pick("Permission denied while accessing the Brim daemon socket.",
                 "访问 Brim 守护进程套接字时权限被拒绝。")
        }
        public var decodingFailed: String {
            pick("Could not decode the daemon response.", "无法解析守护进程返回的数据。")
        }
        public var actionFailed: String { pick("That action did not complete.", "该操作未能完成。") }
        public var chargeLimitFailed: String { pick("Could not set the charge limit.", "无法设置充电上限。") }
        public var topUpFailed: String { pick("Could not top up the battery.", "无法执行单次充满。") }
        public var calibrationFailed: String { pick("Calibration could not start.", "无法开始校准。") }
        public var scheduleFailed: String { pick("Could not save the schedule.", "无法保存定时任务。") }
        public var unknown: String { pick("Something went wrong.", "出现未知问题。") }
        public var transportFailed: String {
            pick("Could not communicate with the Brim daemon.", "无法与 Brim 守护进程通信。")
        }

        /// Keeps server and system messages intact when displaying diagnostic detail.
        public func describe(_ error: DaemonConnectionError) -> String {
            switch error {
            case .httpError(_, let message), .transportError(let message): message
            default: summary(error)
            }
        }

        /// Localized summary for an operation that failed.
        public func summary(_ error: DaemonConnectionError) -> String {
            switch error {
            case .daemonNotRunning: daemonNotRunning
            case .permissionDenied: permissionDenied
            case .decodingError: decodingFailed
            case .httpError(let statusCode, _):
                pick("The daemon rejected the request (HTTP \(statusCode)).",
                     "守护进程拒绝了请求（HTTP \(statusCode)）。")
            case .transportError: transportFailed
            }
        }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }

    // MARK: Onboarding

    public struct Onboarding: Sendable {
        let isChinese: Bool

        public var stepWelcomeTitle: String { pick("Welcome to Brim", "欢迎使用 Brim") }
        public var stepWelcomeBody: String {
            pick("Keep your MacBook's battery healthy with a charge limit that fits how you work.",
                 "给 MacBook 定一个合适的充电上限，常插电也能护住电池寿命。")
        }
        public var stepPermissionTitle: String { pick("Turn on battery care", "开启电池守护") }
        public var stepPermissionBody: String {
            pick("Brim needs your macOS password once so its background service can hold the charge limit while Brim is closed. Nothing leaves this Mac.",
                 "为在后台持续保护您的电池，需要您通过系统密码授权启用本地充电控制服务，数据不会离开这台 Mac。")
        }
        public var technicalDetails: String { pick("View technical details", "查看技术说明") }
        public var stepConflictTitle: String { pick("Avoid double charging rules", "避免双重充电规则") }
        public var stepConflictBody: String {
            pick("If macOS Optimized Battery Charging is on, it can pause below your Brim limit. Turn it off so Brim is the only rule in charge.",
                 "macOS「优化电池充电」若开启，可能在 Brim 上限之前就暂停充电。建议关闭它，由 Brim 统一管理。")
        }
        public var openBatterySettings: String { pick("Open Battery Settings", "打开电池设置") }
        public var conflictDetected: String {
            pick("Optimized Battery Charging looks enabled.", "检测到「优化电池充电」可能已开启。")
        }
        public var conflictUnknown: String {
            pick("Check Battery Settings to confirm the current state.", "请在电池设置中确认当前状态。")
        }
        public var stepLimitTitle: String { pick("Pick a starting limit", "按使用习惯选起点上限") }
        public var stepLimitBody: String {
            pick("You can change this any time from the menu bar or Settings.",
                 "之后可在菜单栏面板或设置里随时调整。")
        }
        public var presetDeskLabel: String { pick("Always plugged in", "长期插电桌面党") }
        public var presetDeskDetail: String { pick("75% keeps the pack coolest", "75% 最护电池") }
        public var presetDailyLabel: String { pick("Balanced office", "日常均衡办公") }
        public var presetDailyDetail: String { pick("80% recommended", "80% 推荐起点") }
        public var presetTravelLabel: String { pick("Frequent travel", "高频移动外勤") }
        public var presetTravelDetail: String { pick("90% for longer runtime", "90% 续航更长") }
        public var recommended: String { pick("Recommended", "推荐") }
        public var stepNotificationsTitle: String { pick("Stay informed", "保持通知") }
        public var stepNotificationsBody: String {
            pick("Get a nudge when a top-up finishes or the battery runs hot.",
                 "单次充满完成或电池过热时会收到提醒。")
        }
        public var stepMenuBarTitle: String { pick("Pick your menu bar style", "选择菜单栏样式") }
        public var stepMenuBarBody: String {
            pick("Show the battery icon, the percentage, or live wattage.",
                 "可显示电池图标、百分比或实时功率。")
        }
        public var stepDoneTitle: String { pick("You're all set", "全部就绪") }
        public var stepDoneBody: String {
            pick("Brim now runs quietly in the menu bar.", "Brim 已在菜单栏安静运行。")
        }
        public var stepOf: String { pick("Step", "步骤") }
        public var skipSetup: String { pick("Skip setup", "跳过设置") }

        func pick(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    }
}

// MARK: - Convenience labels

public extension AppLanguage {
    /// Localized name of this language, always rendered in its own language.
    var localizedTitle: String {
        switch self {
        case .system: "System / 跟随系统"
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }
}
