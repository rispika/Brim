import AppKit
import BrimCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PanelState {
    struct Notice: Identifiable {
        let id = UUID()
        let message: String
    }

    var isPinned = false
    var isOpen = false {
        didSet {
            if !isOpen { notice = nil }
            updateEnergySampling()
        }
    }
    var isEnergyExpanded = false { didSet { updateEnergySampling() } }
    var isEnergyAvailable = false { didSet { updateEnergySampling() } }
    var notice: Notice?
    let energyMonitor = EnergyMonitorViewModel()

    private func updateEnergySampling() {
        energyMonitor.setActive(isOpen && isEnergyExpanded && isEnergyAvailable)
    }
}

@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let store: BrimStore
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panelState = PanelState()
    private static let panelWidth: CGFloat = 360
    private static let minimumHeight: CGFloat = 260
    private static let maximumHeight: CGFloat = 680
    private var contentHeight: CGFloat = 460
    private let actions: PopoverActions
    var onOpenDashboard: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    private let panel = BrimPanel(
        contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: minimumHeight),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(store: BrimStore) {
        self.store = store
        actions = PopoverActions(store: store)
        super.init()
        onOpenDashboard = { [weak self] in self?.showNotice("Dashboard is coming in a future update.") }
        onOpenSettings = { [weak self] in self?.showNotice("Settings are coming in a future update.") }
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            button.setAccessibilityLabel("Brim")
        }
        configurePanel()
        observeStatus()
    }

    private func configurePanel() {
        panel.delegate = self
        panel.title = "Brim"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.level = .popUpMenu
        panel.animationBehavior = .utilityWindow

        let background = PanelBackground(frame: panel.contentLayoutRect)
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        let root = PopoverRootView(
            actions: actions,
            panelState: panelState,
            togglePin: { [weak self] in self?.togglePin() },
            close: { [weak self] in self?.closePanel() },
            openDashboard: { [weak self] in self?.openDashboard() },
            openSettings: { [weak self] in self?.openSettings() },
            contentHeightChanged: { [weak self] in self?.fitContent(height: $0) }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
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

    private func observeStatus() {
        withObservationTracking {
            updateStatusItem()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
        let connected = store.connection == .connected
        if panelState.isEnergyAvailable != connected { panelState.isEnergyAvailable = connected }
    }

    private func updateStatusItem() {
        let connected = store.connection == .connected
        guard let button = statusItem.button else { return }
        let snapshot = store.snapshot
        let state = snapshot?.state
        let charge = state?.currentCharge ?? snapshot?.power?.battery.systemChargePercent ?? snapshot?.calibration?.chargePercent
        let symbol: String
        if !connected {
            symbol = "circle.fill"
        } else if (snapshot?.power?.battery.charging ?? state?.charging) == true {
            symbol = "battery.100percent.bolt"
        } else {
            switch charge {
            case let value? where value >= 88: symbol = "battery.100percent"
            case let value? where value >= 63: symbol = "battery.75percent"
            case let value? where value >= 38: symbol = "battery.50percent"
            case let value? where value >= 13: symbol = "battery.25percent"
            case nil: symbol = "battery.100percent"
            default: symbol = "battery.0percent"
            }
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: connected ? 13 : 7, weight: .medium))
        image?.isTemplate = true
        button.image = image
        button.title = connected ? charge.map { "\($0)%" } ?? "" : ""
        let summary = store.connection.badgeTitle
        button.setAccessibilityValue(button.title.isEmpty ? summary : "\(button.title), \(summary)")
        button.toolTip = "Brim · \(statusSummary)"
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePanel()
        }
    }

    @objc private func togglePanel() {
        if panelState.isOpen { closePanel() } else { openPanel() }
    }

    private func openPanel() {
        guard !panelState.isOpen, statusItem.button?.window != nil else { return }
        resizePanel(anchorToStatusItem: true, animated: false)
        panelState.isOpen = true
        store.setPopoverOpen(true)
        installOutsideClickMonitors()
        panel.makeKeyAndOrderFront(nil)
    }

    func closePanel() {
        guard panelState.isOpen else { return }
        panelState.isOpen = false
        removeOutsideClickMonitors()
        store.setPopoverOpen(false)
        panel.orderOut(nil)
    }

    private func fitContent(height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        contentHeight = ceil(height)
        guard panelState.isOpen else { return }
        resizePanel(anchorToStatusItem: !panelState.isPinned, animated: true)
    }

    private func resizePanel(anchorToStatusItem: Bool, animated: Bool) {
        guard let button = statusItem.button, let window = button.window else { return }
        let item = window.convertToScreen(button.convert(button.bounds, to: nil))
        let statusScreen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: item.midX, y: item.midY)) }
        let screen = (anchorToStatusItem ? statusScreen : panel.screen) ?? window.screen ?? NSScreen.main
        guard let screen else { return }

        let visible = screen.visibleFrame.insetBy(dx: 6, dy: 0)
        let top = anchorToStatusItem ? min(item.minY - 5, visible.maxY) : min(panel.frame.maxY, visible.maxY)
        let minimum = min(Self.minimumHeight, visible.height)
        let maximum = min(Self.maximumHeight, visible.height, max(minimum, top - visible.minY))
        let height = min(max(minimum, contentHeight), maximum)
        let preferredX = anchorToStatusItem ? item.midX - Self.panelWidth / 2 : panel.frame.minX
        let x = max(visible.minX, min(preferredX, visible.maxX - Self.panelWidth))
        let y = max(visible.minY, top - height)
        let frame = NSRect(x: x, y: y, width: Self.panelWidth, height: height)
        guard frame != panel.frame else { return }

        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: panelState.isOpen)
        }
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

        let summary = NSMenuItem(title: statusSummary, action: nil, keyEquivalent: "")
        summary.isEnabled = false
        menu.addItem(summary)
        menu.addItem(.separator())

        addMenuItem(actions.isToppingUpToFull ? "Cancel Top Up" : "Quick Top Up",
                    action: #selector(toggleTopUp), enabled: actions.canToggleTopUp, to: menu)
        if let state = store.snapshot?.state, state.capabilities.adapterControl {
            addMenuItem(state.adapterEnabled == false ? "Stop Discharging" : "Discharge",
                        action: #selector(toggleDischarge), enabled: actions.canToggleDischarge, to: menu)
        }
        menu.addItem(.separator())
        addMenuItem(panelState.isOpen ? "Close Panel" : "Open Panel", action: #selector(togglePanel), to: menu)
        addMenuItem(panelState.isPinned ? "Unpin Panel" : "Pin Panel", action: #selector(togglePin), to: menu)
        menu.addItem(.separator())
        addMenuItem("Dashboard", action: #selector(openDashboard), to: menu)
        addMenuItem("Settings…", action: #selector(openSettings), key: ",", to: menu)
        menu.addItem(.separator())
        addMenuItem("Quit Brim", action: #selector(quit), key: "q", to: menu)

        let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: y), in: button)
    }

    private var statusSummary: String {
        guard store.connection == .connected else { return store.connection.badgeTitle }
        guard let snapshot = store.snapshot, let state = snapshot.state else { return "Daemon connected" }
        let battery = snapshot.power?.battery
        let status = state.presentation(battery: battery, hasCalibration: snapshot.activeCalibration != nil).title
        return (state.currentCharge ?? battery?.systemChargePercent).map { "\($0)% · \(status)" } ?? status
    }

    private func addMenuItem(
        _ title: String, action: Selector, key: String = "", enabled: Bool = true, to menu: NSMenu
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        menu.addItem(item)
    }

    private func showNotice(_ message: String) {
        openPanel()
        panelState.notice = PanelState.Notice(message: message)
    }

    @objc private func toggleTopUp() { actions.toggleTopUp() }
    @objc private func toggleDischarge() { actions.toggleDischarge() }
    @objc private func openDashboard() { onOpenDashboard() }
    @objc private func openSettings() { onOpenSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}

private final class BrimPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PanelBackground: NSVisualEffectView {
    func configureLayer() {
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
        viewDidChangeEffectiveAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
    }
}
