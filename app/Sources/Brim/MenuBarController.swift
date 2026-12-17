import AppKit
import BrimCore
import Observation
import QuartzCore
import SwiftUI

@MainActor
@Observable
final class PanelState {
    var isPinned = false
    var isOpen = false { didSet { updateEnergySampling() } }
    var isEnergyExpanded = false { didSet { updateEnergySampling() } }
    var isEnergyAvailable = false { didSet { updateEnergySampling() } }
    var needsScroll = false
    let energyMonitor = EnergyMonitorViewModel()

    private func updateEnergySampling() {
        energyMonitor.setActive(isOpen && isEnergyExpanded && isEnergyAvailable)
    }
}

@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let store: BrimStore
    private let preferences: AppPreferences
    private let windows: WindowCoordinator
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panelState = PanelState()
    private static let panelWidth: CGFloat = BrimGlass.panelWidth
    private static let minimumHeight: CGFloat = 220
    private var contentHeight: CGFloat = 440
    private var resizeScheduled = false
    private var openGeneration = 0
    private let actions: PopoverActions
    private let panel = BrimPanel(
        contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: minimumHeight),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(store: BrimStore, preferences: AppPreferences, windows: WindowCoordinator) {
        self.store = store
        self.preferences = preferences
        self.windows = windows
        actions = PopoverActions(store: store)
        super.init()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Brim")
        }
        configurePanel()
        observeStatus()
    }

    private func configurePanel() {
        panel.delegate = self
        panel.title = "Brim"
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.level = .popUpMenu
        panel.animationBehavior = .none

        let root = PopoverRootView(
            actions: actions,
            preferences: preferences,
            panelState: panelState,
            togglePin: { [weak self] in self?.togglePin() },
            close: { [weak self] in self?.closePanel() },
            onOpenDashboard: { [weak self] in self?.openDashboard() },
            onOpenSettings: { [weak self] section in
                self?.dismissIfUnpinned()
                self?.windows.showSettings(section)
            },
            onScheduleCalibration: { [weak self] in
                self?.dismissIfUnpinned()
                self?.windows.showCalibrationSchedule()
            },
            onOpenOnboarding: { [weak self] in self?.openOnboarding() },
            contentHeightChanged: { [weak self] in self?.fitContent(height: $0) }
        )
        let hosting = NSHostingView(rootView: BrimLocalizedContent(preferences: preferences, content: root))
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            // Native Apple frosted Liquid Glass (.regular) for crisp Gaussian blur over busy desktops.
            let container = NSView(frame: panel.contentLayoutRect)
            let glass = NSGlassEffectView(frame: container.bounds)
            glass.style = .regular
            glass.cornerRadius = BrimGlass.panelCornerRadius
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView = hosting
            container.addSubview(glass)
            NSLayoutConstraint.activate([
                glass.topAnchor.constraint(equalTo: container.topAnchor),
                glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
            panel.contentView = container
        } else {
            let background = PanelBackground(frame: panel.contentLayoutRect)
            background.material = .hudWindow
            background.blendingMode = .behindWindow
            background.state = .active
            background.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: background.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: background.bottomAnchor),
                hosting.leadingAnchor.constraint(equalTo: background.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            ])
            panel.contentView = background
            background.configureLayer()
        }
    }

    private func observeStatus() {
        let (state, strings, energyAvailable) = withObservationTracking {
            let state = preferences.hideMenuBarIcon ? nil : renderState
            let energyAvailable = store.connection == .connected
                && preferences.popoverLayoutPreset.showsExtendedWidgets
                && preferences.showEnergySectionInPopover
            return (state, preferences.strings, energyAvailable)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
        if panelState.isEnergyAvailable != energyAvailable { panelState.isEnergyAvailable = energyAvailable }
        let visible = state != nil
        if statusItem.isVisible != visible { statusItem.isVisible = visible }
        if let state { updateStatusItem(state, strings: strings) }
    }

    private var renderState: MenuBarRenderState {
        let snapshot = store.snapshot
        let state = snapshot?.state
        let power = snapshot?.power
        var charge = state?.currentCharge ?? power?.battery.systemChargePercent ?? snapshot?.calibration?.chargePercent
        if preferences.preferHardwareCharge, let rawCharge = power?.battery.rawChargePercent, rawCharge.isFinite {
            charge = Int(min(max(rawCharge, 0), 100).rounded())
        }
        let mode = state?.displayStatusMode(battery: power?.battery, hasCalibration: snapshot?.activeCalibration != nil)
            ?? (power?.battery.charging == true ? .charging : .unknown)
        return MenuBarRenderState(
            style: preferences.menuBarStyle, connection: store.connection, chargePercent: charge, statusMode: mode,
            native: state?.chargeControlMode == .native,
            acPowerWatts: power?.calculations.acPower, batteryPowerWatts: power?.calculations.batteryPower,
            systemPowerWatts: power?.calculations.systemPower,
            supplyWarning: power?.hasSupplyWarning(state: state) == true
        )
    }

    private func updateStatusItem(_ state: MenuBarRenderState, strings: BrimL10n) {
        guard let button = statusItem.button else { return }
        let content = MenuBarIconRenderer.render(state, l10n: strings)
        button.image = content.image
        button.title = content.title
        button.imagePosition = content.image == nil ? .noImage : content.showsText ? .imageLeading : .imageOnly
        button.font = content.titleStyle.font
        button.setAccessibilityValue(content.accessibilityValue)
        button.toolTip = content.tooltip
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePanel()
        }
    }

    @objc func togglePanel() {
        if panelState.isOpen { closePanel() } else { openPanel() }
    }

    private func openPanel() {
        guard !panelState.isOpen else { return }
        openGeneration += 1
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Measure the hosted layout while the panel is still logically closed.
        panel.contentView?.layoutSubtreeIfNeeded()
        resizePanel(anchorToStatusItem: true, animated: false)
        if reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().alphaValue = 1
            }
        } else if !panel.isVisible {
            panel.alphaValue = 0
        }
        panel.ignoresMouseEvents = false
        panelState.isOpen = true
        store.setPopoverOpen(true)
        installOutsideClickMonitors()
        panel.makeKeyAndOrderFront(nil)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.11
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    func shutdown() {
        closePanel(animated: false)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func closePanel(animated: Bool = true) {
        guard panelState.isOpen || !animated else { return }
        openGeneration += 1
        let generation = openGeneration
        if panelState.isOpen {
            panelState.isOpen = false
            removeOutsideClickMonitors()
            store.setPopoverOpen(false)
        }
        panel.ignoresMouseEvents = true
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.09
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.openGeneration == generation else { return }
                    self.panel.orderOut(nil)
                }
            }
        } else {
            panel.orderOut(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().alphaValue = 0
            }
        }
    }

    private func fitContent(height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let rounded = ceil(height)
        guard abs(rounded - contentHeight) >= 1 else { return }
        contentHeight = rounded
        guard panelState.isOpen, !resizeScheduled else { return }
        resizeScheduled = true
        // Defer out of SwiftUI's synchronous onGeometryChange layout pass to prevent AppKit double-delta frame shifts.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resizeScheduled = false
                guard self.panelState.isOpen else { return }
                self.resizePanel(anchorToStatusItem: !self.panelState.isPinned, animated: true)
            }
        }
    }

    private func resizePanel(anchorToStatusItem: Bool, animated: Bool) {
        let button = statusItem.button
        let statusWindow = statusItem.isVisible ? button?.window : nil
        let anchor = if anchorToStatusItem, let button, let statusWindow {
            statusWindow.convertToScreen(button.convert(button.bounds, to: nil))
        } else {
            nil as NSRect?
        }
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        let screen = anchorToStatusItem
            ? (statusWindow?.screen ?? pointerScreen ?? NSScreen.main)
            : (panel.screen ?? pointerScreen ?? NSScreen.main)
        guard let screen else { return }

        let visible = screen.visibleFrame.insetBy(dx: 8, dy: 0)
        let top = if let anchor {
            min(anchor.minY - 6, visible.maxY)
        } else if anchorToStatusItem {
            visible.maxY - 6
        } else {
            min(panel.frame.maxY, visible.maxY)
        }
        let minimum = min(Self.minimumHeight, visible.height)
        // Never artificially clamp at 660pt: grow seamlessly to the full available screen height.
        let maximum = max(minimum, top - visible.minY - 12)
        let height = min(max(minimum, contentHeight), maximum)
        let needsScroll = contentHeight > maximum + 1
        if panelState.needsScroll != needsScroll { panelState.needsScroll = needsScroll }
        let preferredX = if let anchor {
            anchor.midX - Self.panelWidth / 2
        } else if anchorToStatusItem {
            visible.maxX - Self.panelWidth
        } else {
            panel.frame.minX
        }
        let x = max(visible.minX, min(preferredX, visible.maxX - Self.panelWidth))
        let y = max(visible.minY + 12, top - height)
        let frame = NSRect(x: x, y: y, width: Self.panelWidth, height: height)
        guard frame != panel.frame else { return }

        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let duration = Self.panelResizeDuration(from: panel.frame.height, to: frame.height)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.0, 0.0, 1.0)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().setFrame(frame, display: panelState.isOpen)
            }
            if let contentView = panel.contentView, contentView.frame.size != frame.size {
                contentView.frame = NSRect(origin: .zero, size: frame.size)
            }
        }
    }

    static func panelResizeDuration(from currentHeight: CGFloat, to targetHeight: CGFloat) -> TimeInterval {
        targetHeight > currentHeight ? 0.19 : 0.14
    }

    func windowDidResignKey(_ notification: Notification) {
        dismissIfUnpinned()
    }

    @objc private func togglePin() {
        panelState.isPinned.toggle()
        panel.level = panelState.isPinned ? .floating : .popUpMenu
        panel.isMovable = panelState.isPinned
        if panelState.isPinned {
            openPanel()
        } else if panelState.isOpen {
            resizePanel(anchorToStatusItem: true, animated: true)
        }
    }

    private func installOutsideClickMonitors() {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel, event.window !== self.statusItem.button?.window {
                    self.dismissIfUnpinned()
                }
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            Task { @MainActor in self?.dismissIfUnpinned() }
        }
    }

    private func removeOutsideClickMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
    }

    private func dismissIfUnpinned() {
        if panelState.isOpen, !panelState.isPinned { closePanel() }
    }

    private func showMenu() {
        guard let button = statusItem.button else { return }
        dismissIfUnpinned()
        let menu = NSMenu()
        menu.autoenablesItems = false
        let strings = preferences.strings
        let state = renderState

        let summary = NSMenuItem(title: statusSummary(state, strings: strings), action: nil, keyEquivalent: "")
        summary.isEnabled = false
        menu.addItem(summary)
        menu.addItem(.separator())

        addMenuItem(actions.isToppingUpToFull ? strings.actions.stopTopUp : strings.actions.topUpNow,
                    action: #selector(toggleTopUp), enabled: actions.canToggleTopUp, to: menu)
        if let state = store.snapshot?.state, state.capabilities.adapterControl {
            addMenuItem(state.adapterEnabled == false ? strings.actions.stopDischarge : strings.actions.discharge,
                        action: #selector(toggleDischarge), enabled: actions.canToggleDischarge, to: menu)
        }
        menu.addItem(.separator())
        addMenuItem(panelState.isOpen
                        ? strings.t("Close Panel", "关闭面板")
                        : strings.t("Open Panel", "打开面板"),
                    action: #selector(togglePanel), to: menu)
        addMenuItem(panelState.isPinned ? strings.app.unpinPanel : strings.app.pinPanel, action: #selector(togglePin), to: menu)
        menu.addItem(.separator())
        addMenuItem(strings.dashboardTitle, action: #selector(openDashboard), to: menu)
        addMenuItem(strings.settingsTitle + "…", action: #selector(openSettings), key: ",", to: menu)
        menu.addItem(.separator())
        addMenuItem(strings.app.quit, action: #selector(quit), key: "q", to: menu)

        let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: y), in: button)
    }

    private func statusSummary(_ state: MenuBarRenderState, strings: BrimL10n) -> String {
        guard state.connection == .connected else { return state.connection.badgeTitle(strings) }
        let status = state.statusMode == .unknown ? strings.status.connected : strings.statusTitle(state.statusMode, native: state.native)
        return state.chargePercent.map { "\($0)% · \(status)" } ?? status
    }

    private func addMenuItem(
        _ title: String, action: Selector, key: String = "", enabled: Bool = true, to menu: NSMenu
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        menu.addItem(item)
    }

    @objc func toggleTopUp() { actions.toggleTopUp() }
    @objc func toggleDischarge() { actions.toggleDischarge() }

    @objc private func openDashboard() {
        dismissIfUnpinned()
        windows.showDashboard()
    }

    @objc private func openSettings() {
        dismissIfUnpinned()
        windows.showSettings()
    }

    private func openOnboarding() {
        dismissIfUnpinned()
        windows.showOnboarding()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

private final class BrimPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PanelBackground: NSVisualEffectView {
    func configureLayer() {
        wantsLayer = true
        layer?.cornerRadius = BrimGlass.panelCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
        viewDidChangeEffectiveAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.18)
                                         : NSColor.black.withAlphaComponent(0.11)).cgColor
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
    }
}
