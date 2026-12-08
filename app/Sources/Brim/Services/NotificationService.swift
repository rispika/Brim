import BrimCore
import Foundation
import Observation
import UserNotifications

// MARK: - Categories

/// The kinds of system notifications Brim can deliver.
///
/// Every case maps to one toggle in ``NotificationPreferences`` and gets its own
/// `UNNotificationCategory` so the notifications can be grouped and filtered in
/// System Settings.
enum BrimNotificationCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case topUpComplete
    case heatProtection
    case calibration
    case schedule
    case daemonDisconnect

    var id: String { rawValue }

    /// Whether the category-specific toggle is on.
    ///
    /// The global ``NotificationPreferences/enabled`` switch is checked separately
    /// by ``NotificationService/post(category:title:body:preferences:)``.
    func isEnabled(in preferences: NotificationPreferences) -> Bool {
        switch self {
        case .topUpComplete: preferences.onTopUpComplete
        case .heatProtection: preferences.onHeatProtection
        case .calibration: preferences.onCalibration
        case .schedule: preferences.onSchedule
        case .daemonDisconnect: preferences.onDaemonDisconnect
        }
    }
}

// MARK: - Service

/// Thin, crash-safe wrapper around `UserNotifications`.
///
/// `UNUserNotificationCenter.current()` raises an Objective-C
/// `NSInternalInconsistencyException` (`bundleProxyForCurrentProcess is nil`) when
/// the process is not a real `.app` bundle — for example a bare SwiftPM binary or
/// a test runner. Every entry point therefore checks ``isRunningInAppBundle``
/// before touching the notification center, and silently degrades to a no-op.
@MainActor
@Observable
final class NotificationService {
    /// Identical notifications inside this window are dropped, so a flapping
    /// daemon cannot flood Notification Center.
    static let deduplicationWindow: TimeInterval = 60

    /// Prefix of every `UNNotificationCategory` and request identifier.
    static let identifierPrefix = "dev.brim.notification."

    /// `true` once the user has granted (or already had) notification permission.
    private(set) var isAuthorized = false

    /// Last connection state seen by ``handleConnectionChange(_:preferences:)``.
    private(set) var isDaemonConnected: Bool?

    private enum Failure {
        case permissionDenied
        case system(any Error)
    }

    private var failure: Failure?

    func errorDescription(_ strings: BrimL10n) -> String? {
        switch failure {
        case nil: nil
        case .permissionDenied:
            strings.t("Notification permission is turned off. Enable Brim in System Settings → Notifications.",
                      "通知权限已关闭。请前往系统设置 → 通知，允许 Brim 发送通知。")
        case .system(let error): error.localizedDescription
        }
    }

    @ObservationIgnored private var categoriesRegistered = false
    @ObservationIgnored private var lastPostedAt: [String: Date] = [:]
    @ObservationIgnored private let now: () -> Date

    /// - Parameter now: Main-actor clock used for deduplication; injectable so
    ///   tests can advance time instead of sleeping.
    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    // MARK: Bundle safety

    /// Whether `UNUserNotificationCenter` may be used by this process without
    /// tripping over a missing bundle proxy.
    static var isRunningInAppBundle: Bool {
        let bundle = Bundle.main
        return bundle.bundleURL.pathExtension == "app" && bundle.bundleIdentifier != nil
    }

    // MARK: Authorization

    /// Requests notification permission the first time and refreshes the cached
    /// authorization state afterwards.
    func requestAuthorizationIfNeeded() async {
        guard Self.isRunningInAppBundle else {
            isAuthorized = false
            failure = nil
            return
        }
        registerCategoriesIfNeeded()
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            do {
                isAuthorized = try await center.requestAuthorization(options: [.alert, .sound])
                failure = isAuthorized ? nil : .permissionDenied
            } catch {
                isAuthorized = false
                failure = .system(error)
            }
        case .authorized, .provisional, .ephemeral:
            isAuthorized = true
            failure = nil
        case .denied:
            isAuthorized = false
            failure = .permissionDenied
        @unknown default:
            isAuthorized = false
        }
    }

    /// Re-reads the current authorization status without prompting.
    func refreshAuthorizationStatus() async {
        guard Self.isRunningInAppBundle else {
            isAuthorized = false
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: isAuthorized = true
        case .denied, .notDetermined: isAuthorized = false
        @unknown default: isAuthorized = false
        }
    }

    // MARK: Delivery

    /// Delivers a notification when the global switch *and* the matching
    /// category toggle are on.
    ///
    /// - Returns: `true` when a request was handed to the system.
    @discardableResult
    func post(
        category: BrimNotificationCategory,
        title: String,
        body: String,
        preferences: NotificationPreferences
    ) -> Bool {
        guard preferences.enabled, category.isEnabled(in: preferences) else { return false }
        guard Self.isRunningInAppBundle, isAuthorized else { return false }

        let deduplicationKey = "\(category.rawValue)|\(title)|\(body)"
        if isWithinDeduplicationWindow(deduplicationKey) { return false }
        lastPostedAt[deduplicationKey] = now()
        purgeExpiredDeduplicationEntries()

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = Self.identifierPrefix + category.rawValue
        content.threadIdentifier = Self.identifierPrefix + category.rawValue
        content.userInfo = ["category": category.rawValue]

        let request = UNNotificationRequest(
            identifier: Self.identifierPrefix + category.rawValue,
            content: content,
            trigger: nil
        )
        let center = UNUserNotificationCenter.current()
        Task { [weak self] in
            do {
                try await center.add(request)
            } catch {
                self?.failure = .system(error)
            }
        }
        return true
    }

    /// Forgets the deduplication history, e.g. when the daemon reconnects.
    func resetDeduplicationHistory() {
        lastPostedAt.removeAll()
    }

    // MARK: Daemon events

    /// Translates daemon events into bilingual notifications.
    ///
    /// Only user-visible state changes are shown: a one-time charge finishing or
    /// being canceled, heat protection engaging, calibration milestone phases,
    /// and scheduled rules that ran or failed. Everything else is ignored.
    func handleEvent(_ event: DaemonEvent, preferences: AppPreferences) {
        guard let payload = try? event.decodePayload() else { return }
        let notifications = preferences.notifications
        let strings = preferences.strings

        switch payload {
        case let .chargeOnceAction(action):
            handleChargeOnce(action, notifications: notifications, strings: strings)
        case let .heatProtection(heat):
            handleHeatProtection(heat, preferences: preferences, notifications: notifications,
                                 strings: strings)
        case let .calibrationPhase(phase):
            handleCalibrationPhase(phase, notifications: notifications, strings: strings)
        case let .schedule(schedule):
            handleSchedule(schedule, notifications: notifications, strings: strings)
        case .calibrationAction, .stateChanged, .unknown:
            return
        }
    }

    /// Tracks daemon connectivity and notifies when a live connection drops.
    ///
    /// The 60-second deduplication window keeps a flapping daemon from spamming:
    /// only the first disconnect inside the window is delivered.
    func handleConnectionChange(_ connection: DaemonConnectionState, preferences: AppPreferences) {
        let wasConnected = isDaemonConnected
        let isConnected = connection == .connected
        isDaemonConnected = isConnected
        guard wasConnected == true, !isConnected else {
            // A fresh connection clears the cooldown so a later outage is heard.
            if isConnected { resetDeduplicationHistory() }
            return
        }
        let strings = preferences.strings
        post(
            category: .daemonDisconnect,
            title: strings.t("Brim lost the daemon", "Brim 与守护进程断开"),
            body: strings.t(
                "Charging limits stay as they are. Brim reconnects automatically.",
                "充电上限保持不变，Brim 会自动重新连接。"
            ),
            preferences: preferences.notifications
        )
    }

    // MARK: Event translation

    private func handleChargeOnce(
        _ event: ChargeOnceActionEvent,
        notifications: NotificationPreferences,
        strings: BrimL10n
    ) {
        switch event.action.lowercased() {
        case "complete":
            post(
                category: .topUpComplete,
                title: strings.t("Top-up complete", "单次充满完成"),
                body: strings.t(
                    "The battery reached \(event.target)%. Your charge limit applies again.",
                    "电池电量已达 \(event.target)%，已恢复充电上限。"
                ),
                preferences: notifications
            )
        case "cancel":
            post(
                category: .topUpComplete,
                title: strings.t("Top-up canceled", "已取消单次充满"),
                body: strings.t(
                    "Your charge limit applies again.",
                    "已恢复充电上限。"
                ),
                preferences: notifications
            )
        default:
            return
        }
    }

    private func handleHeatProtection(
        _ event: HeatProtectionEvent,
        preferences: AppPreferences,
        notifications: NotificationPreferences,
        strings: BrimL10n
    ) {
        guard event.active else { return }
        let temperature = preferences.temperatureUnit.format(event.temperatureC)
        let threshold = preferences.temperatureUnit.format(event.thresholdC)
        post(
            category: .heatProtection,
            title: strings.t("Battery is running hot", "电池温度过高"),
            body: strings.t(
                "\(temperature) is above the \(threshold) limit, so charging paused.",
                "\(temperature) 已超过 \(threshold) 上限，已暂停充电。"
            ),
            preferences: notifications
        )
    }

    private func handleCalibrationPhase(
        _ event: CalibrationPhaseEvent,
        notifications: NotificationPreferences,
        strings: BrimL10n
    ) {
        guard event.from != event.to else { return }
        guard let copy = Self.calibrationCopy(
            phase: event.to, from: event.from, message: event.message, strings: strings
        ) else { return }
        post(category: .calibration, title: copy.title, body: copy.body, preferences: notifications)
    }

    private func handleSchedule(
        _ event: ScheduleDaemonEvent,
        notifications: NotificationPreferences,
        strings: BrimL10n
    ) {
        let name = event.ruleName.isEmpty ? event.ruleId : event.ruleName
        let displayName = name.isEmpty ? strings.t("a scheduled action", "某个定时任务") : name
        switch event.type {
        case "schedule.triggered":
            post(
                category: .schedule,
                title: strings.t("Scheduled action ran", "定时任务已执行"),
                body: strings.t("“\(displayName)” just ran.", "“\(displayName)” 已执行。"),
                preferences: notifications
            )
        case "schedule.error":
            var body = strings.t(
                "“\(displayName)” could not run.", "“\(displayName)” 无法执行。")
            if let error = event.error, !error.isEmpty {
                body += " " + error
            }
            post(
                category: .schedule,
                title: strings.t("Scheduled action failed", "定时任务失败"),
                body: body,
                preferences: notifications
            )
        default:
            return
        }
    }

    /// Bilingual copy for a calibration phase transition.
    private static func calibrationCopy(
        phase: String,
        from: String,
        message: String?,
        strings: BrimL10n
    ) -> (title: String, body: String)? {
        switch phase {
        case "DischargeToThreshold":
            return (
                strings.t("Calibration started", "校准开始"),
                strings.t("Discharging to the calibration threshold first.",
                          "正在先放电到校准阈值。")
            )
        case "ChargeToFull":
            return (
                strings.t("Charging to full", "正在单次充满"),
                strings.t("Let the battery charge to 100% for calibration.",
                          "请让电池充满到 100% 以完成校准。")
            )
        case "HoldAfterFull":
            return (
                strings.t("Holding at full charge", "保持满电"),
                strings.t("Calibration keeps the battery at 100% before draining it.",
                          "校准会先保持 100% 电量，然后再放电。")
            )
        case "DischargeAfterHold":
            return (
                strings.t("Restoring your limits", "正在恢复充电上限"),
                strings.t("Discharging so your charge limit can be restored.",
                          "正在放电，以便恢复你的充电上限。")
            )
        case "RestoreAndFinish":
            return (
                strings.t("Calibration complete", "校准完成"),
                strings.t("Your charge limits are restored.", "充电上限已恢复。")
            )
        case "Error":
            var body = strings.t(
                "Calibration stopped because of an error.", "校准因错误而停止。")
            if let message, !message.isEmpty {
                body += " " + message
            }
            return (strings.t("Calibration stopped", "校准已停止"), body)
        case "Idle":
            // Leaving a running phase for Idle without an error means the user
            // canceled calibration.
            guard from != "Idle", from != "Error" else { return nil }
            return (
                strings.t("Calibration canceled", "校准已取消"),
                strings.t("Your previous charge settings apply again.",
                          "已恢复之前的充电设置。")
            )
        default:
            return nil
        }
    }

    // MARK: Helpers

    private func isWithinDeduplicationWindow(_ key: String) -> Bool {
        guard let posted = lastPostedAt[key] else { return false }
        return now().timeIntervalSince(posted) < Self.deduplicationWindow
    }

    private func purgeExpiredDeduplicationEntries() {
        let cutoff = now().addingTimeInterval(-Self.deduplicationWindow)
        lastPostedAt = lastPostedAt.filter { $0.value > cutoff }
    }

    private func registerCategoriesIfNeeded() {
        guard !categoriesRegistered else { return }
        categoriesRegistered = true
        let categories: Set<UNNotificationCategory> = Set(
            BrimNotificationCategory.allCases.map { category in
                UNNotificationCategory(
                    identifier: Self.identifierPrefix + category.rawValue,
                    actions: [],
                    intentIdentifiers: [],
                    options: []
                )
            }
        )
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }
}
