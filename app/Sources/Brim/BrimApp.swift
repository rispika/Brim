import AppKit
import BrimCore
import Observation
import CoreWLAN

@main
enum BrimApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = BrimAppDelegate()
        delegate.observeDockIcon()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
private final class BrimAppDelegate: NSObject, NSApplicationDelegate {
    private var contextTask: Task<Void, Never>?
    private let store = BrimStore()
    private let preferences = AppPreferences()
    private let notificationService = NotificationService()
    private let hotkeyService = GlobalHotkeyService()
    private let loginItemService = LoginItemService()
    private lazy var windowCoordinator = WindowCoordinator(
        store: store, preferences: preferences, loginItemService: loginItemService,
        notificationService: notificationService, hotkeyService: hotkeyService
    )
    private var menuBarController: MenuBarController?
    private var lastConnection: DaemonConnectionState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarController = MenuBarController(store: store, preferences: preferences, windows: windowCoordinator)
        observeLanguage()
        observeConnection()
        store.onDaemonEvent = { [weak self] event in
            guard let self else { return }
            notificationService.handleEvent(event, preferences: preferences)
        }
        hotkeyService.registerAll { [weak self] action in self?.handleHotkey(action) }
        loginItemService.refresh()
        Task { [notificationService] in await notificationService.refreshAuthorizationStatus() }
        store.start()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(contextChanged),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(contextChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        contextTask = Task { [weak self, preferences] in
            while !Task.isCancelled {
                preferences.refreshNotifications()
                await self?.pushContext()
                try? await Task.sleep(for: .seconds(20))
            }
        }

        if !preferences.onboardingCompleted, ProcessInfo.processInfo.environment["BRIM_SKIP_ONBOARDING"] != "1" {
            windowCoordinator.showOnboarding()
        } else if preferences.showDockIcon || preferences.hideMenuBarIcon {
            windowCoordinator.showDashboard()
        }
    }

    private var contextRefresh: Task<Void, Never>?

    @objc private func contextChanged(_ notification: Notification) {
        contextRefresh?.cancel()
        contextRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.pushContext()
        }
    }

    private func pushContext() async {
        let client = DaemonClient(socketPath: store.socketPath)
        if let profiles = store.snapshot?.state?.smart?.profiles, profiles.contains(where: { $0.enabled }) {
            let displays = NSScreen.screens.compactMap { screen -> String? in
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                      CGDisplayIsBuiltin(id) == 0 else { return nil }
                return screen.localizedName
            }
            let needsSSID = profiles.contains { $0.enabled && !$0.ssid.isEmpty }
            let ssid = needsSSID ? CWWiFiClient.shared().interface()?.ssid() : nil
            _ = try? await client.smart(.desktop(displays, ssid: ssid ?? ""))
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        preferences.refreshSystemLanguage()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows { return true }
        windowCoordinator.showDashboard()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBarController?.shutdown()
        menuBarController = nil
        hotkeyService.unregisterAll()
        store.onDaemonEvent = nil
        contextTask?.cancel()
        contextRefresh?.cancel()
        store.stop()
    }

    private func observeConnection() {
        guard menuBarController != nil else { return }
        let connection = withObservationTracking {
            store.connection
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeConnection() }
        }
        guard connection != lastConnection else { return }
        lastConnection = connection
        notificationService.handleConnectionChange(connection, preferences: preferences)
    }

    func observeDockIcon() {
        let showDockIcon = withObservationTracking {
            preferences.showDockIcon
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDockIcon() }
        }
        NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
    }

    private func observeLanguage() {
        guard menuBarController != nil else { return }
        let strings = withObservationTracking {
            preferences.strings
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLanguage() }
        }
        installMainMenu(strings)
        windowCoordinator.updateTitles()
    }

    private func installMainMenu(_ strings: BrimL10n) {
        let mainMenu = NSMenu()
        let appMenu = NSMenu(title: strings.app.name)
        let settings = appMenu.addItem(withTitle: strings.settingsTitle + "…",
                                       action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: strings.app.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editMenu = NSMenu(title: strings.t("Edit", "编辑"))
        editMenu.addItem(withTitle: strings.t("Cut", "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: strings.t("Copy", "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: strings.t("Paste", "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: strings.t("Select All", "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowMenu = NSMenu(title: strings.t("Window", "窗口"))
        windowMenu.addItem(withTitle: strings.actions.close,
                           action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        for submenu in [appMenu, editMenu, windowMenu] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            mainMenu.addItem(item)
        }
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func openSettings() {
        windowCoordinator.showSettings()
    }

    private func handleHotkey(_ action: GlobalHotkeyAction) {
        switch action {
        case .togglePopover: menuBarController?.togglePanel()
        case .toggleTopUp: menuBarController?.toggleTopUp()
        case .toggleDischarge: menuBarController?.toggleDischarge()
        case .openDashboard: windowCoordinator.showDashboard()
        }
    }
}
