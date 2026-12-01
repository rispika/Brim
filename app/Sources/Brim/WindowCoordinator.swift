import AppKit
import BrimCore
import SwiftUI

@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private let store: BrimStore
    private let preferences: AppPreferences
    private let loginItemService: LoginItemService
    private let notificationService: NotificationService
    private let hotkeyService: GlobalHotkeyService
    private var dashboardWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    init(store: BrimStore, preferences: AppPreferences, loginItemService: LoginItemService,
         notificationService: NotificationService, hotkeyService: GlobalHotkeyService) {
        self.store = store
        self.preferences = preferences
        self.loginItemService = loginItemService
        self.notificationService = notificationService
        self.hotkeyService = hotkeyService
    }

    func showDashboard() {
        if let dashboardWindow {
            show(dashboardWindow)
            return
        }
        let window = makeWindow(title: preferences.strings.dashboardTitle, size: NSSize(width: 920, height: 660),
                                minimum: NSSize(width: 760, height: 560))
        host(DashboardView(store: store, preferences: preferences), in: window)
        dashboardWindow = window
        show(window)
    }

    func showSettings() {
        if let settingsWindow {
            show(settingsWindow)
            return
        }
        let root = SettingsView(
            store: store, preferences: preferences, loginItemService: loginItemService,
            notificationService: notificationService, globalHotkeyService: hotkeyService
        ) { [store, preferences, weak self] in
            DiagnosticsSettingsView(store: store, preferences: preferences) { [weak self] in
                self?.showOnboarding()
            }
        }
        let window = makeWindow(title: preferences.strings.settingsTitle, size: NSSize(width: 820, height: 580),
                                minimum: NSSize(width: 760, height: 520))
        host(root, in: window)
        settingsWindow = window
        show(window)
    }

    func showOnboarding() {
        if let onboardingWindow, onboardingWindow.isVisible {
            show(onboardingWindow)
            return
        }
        let window = onboardingWindow ?? makeWindow(title: preferences.strings.setupDaemonTitle,
                                                    size: NSSize(width: 560, height: 490))
        let root = OnboardingView(store: store, preferences: preferences) { [weak self] in
            self?.closeOnboarding()
        }
        host(root.frame(maxWidth: .infinity, maxHeight: .infinity), in: window)
        onboardingWindow = window
        show(window)
    }

    func closeOnboarding() {
        onboardingWindow?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === onboardingWindow else { return }
        window.contentView = nil
    }

    func updateTitles() {
        let strings = preferences.strings
        dashboardWindow?.title = strings.dashboardTitle
        settingsWindow?.title = strings.settingsTitle
        onboardingWindow?.title = strings.setupDaemonTitle
    }

    private func makeWindow(title: String, size: NSSize, minimum: NSSize? = nil) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable]
        if minimum != nil { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: style, backing: .buffered, defer: false)
        window.title = title
        window.delegate = self
        window.isReleasedWhenClosed = false
        if let minimum { window.minSize = minimum }
        window.center()
        return window
    }

    private func show(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func host<Content: View>(_ root: Content, in window: NSWindow) {
        // Keep SwiftUI's window sizing and navigation title separate from the NSWindow.
        let hostingView = NSHostingView(rootView: root)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame: window.contentLayoutRect)
        container.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        window.contentView = container
    }
}

extension BrimL10n {
    var dashboardTitle: String { t("Dashboard", "仪表盘") }
    var settingsTitle: String { t("Settings", "设置") }
    var setupDaemonTitle: String { t("Setup Brim Daemon", "设置 Brim 守护进程") }
}
