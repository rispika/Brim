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

    /// Localized-ready description of the current registration state.
    private(set) var statusDescription: String

    /// Localized-ready description of the last failure, if any.
    private(set) var lastError: String?

    /// `true` while a register/unregister call is in flight.
    private(set) var isWorking = false

    @ObservationIgnored private let bundlePath: String
    @ObservationIgnored private let isRunningInAppBundle: Bool

    init(bundle: Bundle = .main) {
        bundlePath = bundle.bundleURL.path
        let isApp = bundle.bundleURL.pathExtension == "app" && bundle.bundleIdentifier != nil
        isRunningInAppBundle = isApp
        if isApp {
            let status = SMAppService.mainApp.status
            statusDescription = Self.describe(status: status)
            isEnabled = status == .enabled
            lastError = nil
        } else {
            statusDescription = Self.outsideBundleMessage
            lastError = Self.outsideBundleMessage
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
            statusDescription = Self.outsideBundleMessage
            lastError = Self.outsideBundleMessage
            return
        }
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        statusDescription = Self.describe(status: status)
        lastError = nil
    }

    // MARK: Mutation

    /// Registers or unregisters Brim as a login item.
    func setEnabled(_ enabled: Bool) async {
        guard isRunningInAppBundle else {
            isEnabled = false
            statusDescription = Self.outsideBundleMessage
            lastError = Self.outsideBundleMessage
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
            lastError = Self.approvalRequiredMessage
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
            lastError = Self.describe(error: error, bundlePath: bundlePath)
            // Reflect what the system actually reports after the failure.
            let status = service.status
            isEnabled = status == .enabled
            statusDescription = Self.describe(status: status)
        }
    }

    /// Opens System Settings → General → Login Items for the user.
    func openSystemSettings() {
        guard isRunningInAppBundle else { return }
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: Copy

    private static var outsideBundleMessage: String {
        "Launch at login needs the Brim.app bundle. Run the packaged app to enable it."
    }

    private static func describe(status: SMAppService.Status) -> String {
        switch status {
        case .enabled: "Brim opens automatically when you log in."
        case .notRegistered: "Brim does not open automatically at login."
        case .requiresApproval: approvalRequiredMessage
        case .notFound: "macOS could not find the Brim login item."
        @unknown default: "Login item status is unavailable."
        }
    }

    private static var approvalRequiredMessage: String {
        "Allow Brim in System Settings → Login Items to finish enabling it."
    }

    private static func describe(error: any Error, bundlePath: String) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case kSMErrorAlreadyRegistered:
            return "Brim is already registered to open at login."
        case kSMErrorJobNotFound:
            return "Brim was not registered as a login item."
        case kSMErrorLaunchDeniedByUser:
            return "Login was denied. Allow Brim in System Settings → Login Items."
        case kSMErrorInvalidSignature:
            return "Brim must be code signed to run at login. "
                + "The app at \(bundlePath) is not signed correctly."
        default:
            return "Could not update the login item. \(nsError.localizedDescription)"
        }
    }
}
