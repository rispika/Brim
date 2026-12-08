import BrimCore
import Foundation
import Observation
import ServiceManagement

// MARK: - Service

/// Launch-at-login control backed by `ServiceManagement.SMAppService.mainApp`.
///
/// `SMAppService` requires a code-signed app bundle. When Brim runs as a bare
/// SwiftPM binary the calls fail, so the service detects that up front and
/// reports a clear, localized-ready explanation instead of surfacing a raw
/// `kSMErrorInvalidSignature` code.
@MainActor
@Observable
final class LoginItemService {
    /// `true` when macOS will launch Brim at login.
    private(set) var isEnabled = false

    private var status: SMAppService.Status?
    private var failure: NSError?

    func statusDescription(_ strings: BrimL10n) -> String {
        switch status {
        case nil:
            strings.t("Launch at login needs the Brim.app bundle. Run the packaged app to enable it.",
                      "请运行打包后的 Brim.app 以启用登录时启动。")
        case .enabled:
            strings.t("Brim opens automatically when you log in.", "Brim 会在你登录时自动打开。")
        case .notRegistered:
            strings.t("Brim does not open automatically at login.", "Brim 不会在登录时自动打开。")
        case .requiresApproval:
            strings.t("Allow Brim in System Settings → Login Items to finish enabling it.",
                      "请前往系统设置 → 登录项，允许 Brim 登录时启动。")
        case .notFound:
            strings.t("macOS could not find the Brim login item.", "macOS 找不到 Brim 的登录项。")
        case .some:
            strings.t("Login item status is unavailable.", "登录项状态不可用。")
        }
    }

    func errorDescription(_ strings: BrimL10n) -> String? {
        guard let failure else { return nil }
        switch failure.code {
        case kSMErrorAlreadyRegistered:
            return strings.t("Brim is already registered to open at login.", "Brim 已注册为登录项。")
        case kSMErrorJobNotFound:
            return strings.t("Brim was not registered as a login item.", "Brim 尚未注册为登录项。")
        case kSMErrorLaunchDeniedByUser:
            return strings.t("Login was denied. Allow Brim in System Settings → Login Items.",
                             "登录启动已被拒绝。请前往系统设置 → 登录项，允许 Brim 登录时启动。")
        case kSMErrorInvalidSignature:
            return strings.t("Brim must be code signed to run at login. The app at \(bundlePath) is not signed correctly.",
                             "Brim 必须通过代码签名才能登录时启动。位于 \(bundlePath) 的应用签名无效。")
        default:
            return strings.t("Could not update the login item. \(failure.localizedDescription)",
                             "无法更新登录项。\(failure.localizedDescription)")
        }
    }

    /// `true` while a register/unregister call is in flight.
    private(set) var isWorking = false

    @ObservationIgnored private let bundlePath: String
    @ObservationIgnored private let isRunningInAppBundle: Bool

    init(bundle: Bundle = .main) {
        bundlePath = bundle.bundleURL.path
        let isApp = bundle.bundleURL.pathExtension == "app" && bundle.bundleIdentifier != nil
        isRunningInAppBundle = isApp
        if isApp {
            status = SMAppService.mainApp.status
            isEnabled = status == .enabled
        }
    }

    // MARK: State

    /// Whether launch-at-login can be controlled by this process at all.
    var isSupported: Bool { isRunningInAppBundle }

    /// `true` when the user has to approve Brim in System Settings → Login Items.
    var requiresApproval: Bool {
        guard isRunningInAppBundle else { return false }
        return SMAppService.mainApp.status == .requiresApproval
    }

    /// Re-reads the registration status from the system.
    func refresh() {
        guard isRunningInAppBundle else {
            isEnabled = false
            return
        }
        status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        failure = nil
    }

    // MARK: Mutation

    /// Registers or unregisters Brim as a login item.
    func setEnabled(_ enabled: Bool) async {
        guard isRunningInAppBundle else {
            isEnabled = false
            return
        }
        guard !isWorking else { return }

        let service = SMAppService.mainApp
        // Nothing to do when the requested state already matches, but still pick
        // up a user's change from System Settings.
        if (service.status == .enabled) == enabled, !requiresApproval {
            refresh()
            return
        }
        // Registered but waiting on the user: registering again would only return
        // `kSMErrorAlreadyRegistered`, so explain what to do instead.
        if enabled, service.status == .requiresApproval {
            refresh()
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            if enabled {
                try service.register()
            } else {
                try await service.unregister()
            }
            refresh()
        } catch {
            failure = error as NSError
            // Reflect what the system actually reports after the failure.
            status = service.status
            isEnabled = status == .enabled
        }
    }

    /// Opens System Settings → General → Login Items for the user.
    func openSystemSettings() {
        guard isRunningInAppBundle else { return }
        SMAppService.openSystemSettingsLoginItems()
    }
}
