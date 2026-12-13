import AppKit
import BrimCore
import SwiftUI

@MainActor @Observable
final class DashboardVisibility {
    var dashboardVisible = false
}

@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private let store: BrimStore
    private let preferences: AppPreferences
    private let loginItemService: LoginItemService
    private let notificationService: NotificationService
    private let hotkeyService: GlobalHotkeyService
    private let visibility = DashboardVisibility()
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
        let window = makeGlassWindow(
            title: preferences.strings.dashboardTitle,
            size: NSSize(width: 960, height: 680),
            minimum: NSSize(width: 760, height: 560),
            material: .hudWindow
        )
        host(DashboardView(store: store, preferences: preferences, visibility: visibility), in: window, material: .hudWindow)
        dashboardWindow = window
        show(window)
    }

    private let settingsRoute = SettingsRoute()

    func showCalibrationSchedule() {
        settingsRoute.automationSubPage = .secondary
        showSettings(.automation)
    }

    func showSettings(_ section: SettingsSection? = nil) {
        if let section { settingsRoute.section = section }
        if let settingsWindow {
            show(settingsWindow)
            return
        }
        var root = SettingsView(
            store: store, preferences: preferences, loginItemService: loginItemService,
            notificationService: notificationService, globalHotkeyService: hotkeyService
        ) { [store, preferences, weak self] in
            DiagnosticsSettingsView(store: store, preferences: preferences) { [weak self] in
                self?.showOnboarding()
            }
        }
        root.route = settingsRoute
        let window = makeGlassWindow(
            title: preferences.strings.settingsTitle,
            size: NSSize(width: 840, height: 590),
            minimum: NSSize(width: 760, height: 520),
            material: .underWindowBackground
        )
        host(root, in: window, material: .underWindowBackground)
        settingsWindow = window
        show(window)
    }

    func showOnboarding() {
        if let onboardingWindow, onboardingWindow.isVisible {
            show(onboardingWindow)
            return
        }
        let window = onboardingWindow ?? makeGlassWindow(
            title: preferences.strings.setupDaemonTitle,
            size: NSSize(width: 572, height: 548),
            material: .hudWindow
        )
        let root = OnboardingWindowContent(store: store, preferences: preferences) { [weak self] in
            self?.closeOnboarding()
        }
        host(root, in: window, material: .hudWindow)
        onboardingWindow = window
        show(window)
    }

    func closeOnboarding() {
        onboardingWindow?.close()
    }

    func windowDidMiniaturize(_ notification: Notification) { updateVisibility() }
    func windowDidDeminiaturize(_ notification: Notification) { updateVisibility() }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateVisibility() }

    private func updateVisibility() {
        guard let window = dashboardWindow else { return }
        visibility.dashboardVisible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === dashboardWindow {
            window.contentView = nil
            visibility.dashboardVisible = false
            dashboardWindow = nil
        } else if window === onboardingWindow {
            window.contentView = nil
        }
    }

    func updateTitles() {
        let strings = preferences.strings
        dashboardWindow?.title = strings.dashboardTitle
        settingsWindow?.title = strings.settingsTitle
        onboardingWindow?.title = strings.setupDaemonTitle
    }

    private func makeGlassWindow(
        title: String,
        size: NSSize,
        minimum: NSSize? = nil,
        material: NSVisualEffectView.Material
    ) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if minimum != nil { style.insert(.resizable) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.delegate = self
        window.isReleasedWhenClosed = false
        if let minimum { window.minSize = minimum }
        window.center()
        return window
    }

    private func show(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        updateVisibility()
        NSApp.activate()
    }

    private func host<Content: View>(
        _ root: Content,
        in window: NSWindow,
        material: NSVisualEffectView.Material
    ) {
        let hostingView = NSHostingView(rootView: BrimLocalizedContent(preferences: preferences, content: root))
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let container = NSView(frame: window.contentLayoutRect)
            let glass = NSGlassEffectView(frame: container.bounds)
            glass.style = .regular
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView = hostingView
            container.addSubview(glass)
            NSLayoutConstraint.activate([
                glass.topAnchor.constraint(equalTo: container.topAnchor),
                glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
            window.contentView = container
        } else {
            let backdrop = GlassWindowBackdrop(material: material, frame: window.contentLayoutRect)
            backdrop.addSubview(hostingView)
            NSLayoutConstraint.activate([
                hostingView.topAnchor.constraint(equalTo: backdrop.topAnchor),
                hostingView.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
                hostingView.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                hostingView.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            ])
            window.contentView = backdrop
        }
    }
}

struct BrimLocalizedContent<Content: View>: View {
    let preferences: AppPreferences
    let content: Content

    var body: some View {
        content.environment(\.locale, preferences.strings.locale)
    }
}

private struct OnboardingWindowContent: View {
    let store: BrimStore
    let preferences: AppPreferences
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            BrimWindowHeader(title: preferences.strings.setupDaemonTitle)
            OnboardingView(store: store, preferences: preferences, onComplete: onFinish)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension BrimL10n {
    var dashboardTitle: String { t("Dashboard", "仪表盘") }
    var settingsTitle: String { t("Settings", "设置") }
    var setupDaemonTitle: String { t("Welcome to Brim", "欢迎使用 Brim") }
}

// MARK: - Shared Floating Liquid Glass Chrome & Numeric Motion Helpers

private struct BrimFloatingGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content
                .background {
                    Capsule().fill(BrimGlass.neutralFill(for: colorScheme, elevated: true))
                }
                .overlay {
                    Capsule()
                        .strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        }
    }
}

private struct BrimFloatingGlassCircleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .circle)
        } else {
            content
                .background {
                    Circle().fill(BrimGlass.neutralFill(for: colorScheme, elevated: true))
                }
                .overlay {
                    Circle()
                        .strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        }
    }
}

private struct BrimSoftTopScrollEdgeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

extension View {
    func brimFloatingGlassCapsule() -> some View {
        modifier(BrimFloatingGlassCapsuleModifier())
    }

    func brimFloatingGlassCircle() -> some View {
        modifier(BrimFloatingGlassCircleModifier())
    }

    func brimSoftTopScrollEdge() -> some View {
        modifier(BrimSoftTopScrollEdgeModifier())
    }

    func brimNumericTransition<V: Equatable>(_ value: V, reduceMotion: Bool) -> some View {
        self
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: value)
    }
}
