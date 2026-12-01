import AppKit
import BrimCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PanelState {
    var isPinned = false
}

@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let store: BrimStore
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panelState = PanelState()
    private static let panelSize = NSSize(width: 344, height: 300)
    private let panel = BrimPanel(
        contentRect: NSRect(origin: .zero, size: MenuBarController.panelSize),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private var panelOpen = false
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(store: BrimStore) {
        self.store = store
        super.init()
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
        background.configureLayer()
        let root = PopoverRootView(store: store, panelState: panelState) { [weak self] in self?.togglePin() }
        let hosting = NSHostingView(rootView: root)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: background.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: background.trailingAnchor),
        ])
        panel.contentView = background
    }

    private func observeStatus() {
        withObservationTracking {
            updateStatusItem()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let connected = store.connection == .connected
        let state = store.snapshot?.state
        let charge = state?.currentCharge ?? store.snapshot?.calibration?.chargePercent
        let symbol: String
        if !connected {
            symbol = "circle.fill"
        } else if state?.charging == true {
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
        button.toolTip = "Brim · \(summary)"
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePanel()
        }
    }

    @objc private func togglePanel() {
        if panelOpen { closePanel() } else { openPanel() }
    }

    private func openPanel() {
        guard !panelOpen, let button = statusItem.button, let window = button.window else { return }
        let item = window.convertToScreen(button.convert(button.bounds, to: nil))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: item.midX, y: item.midY)) })
            ?? window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame.insetBy(dx: 6, dy: 6)
            let size = NSSize(width: min(Self.panelSize.width, visible.width),
                              height: min(Self.panelSize.height, visible.height))
            let x = min(max(item.midX - size.width / 2, visible.minX), visible.maxX - size.width)
            let y = min(max(item.minY - size.height - 5, visible.minY), visible.maxY - size.height)
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: false)
        }
        panelOpen = true
        store.setPopoverOpen(true)
        installOutsideClickMonitors()
        panel.makeKeyAndOrderFront(nil)
    }

    func closePanel() {
        guard panelOpen else { return }
        panelOpen = false
        removeOutsideClickMonitors()
        store.setPopoverOpen(false)
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        dismissIfUnpinned()
    }

    @objc private func togglePin() {
        panelState.isPinned.toggle()
        panel.level = panelState.isPinned ? .floating : .popUpMenu
        panel.isMovable = panelState.isPinned
        if panelState.isPinned { openPanel() }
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
        if panelOpen, !panelState.isPinned { closePanel() }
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

        addMenuItem("Quick Top Up", action: #selector(quickTopUp), enabled: store.canQuickTopUp, to: menu)
        addMenuItem(panelOpen ? "Close Panel" : "Open Panel", action: #selector(togglePanel), to: menu)
        addMenuItem(panelState.isPinned ? "Unpin Panel" : "Pin Panel", action: #selector(togglePin), to: menu)
        menu.addItem(.separator())
        addMenuItem("Quit Brim", action: #selector(quit), key: "q", to: menu)

        let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: y), in: button)
    }

    private var statusSummary: String {
        guard store.connection == .connected else { return store.connection.badgeTitle }
        guard let state = store.snapshot?.state else { return "Daemon connected" }
        return state.currentCharge.map { "\($0)% · \(state.powerStatus)" } ?? state.powerStatus
    }

    private func addMenuItem(
        _ title: String, action: Selector, key: String = "", enabled: Bool = true, to menu: NSMenu
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        menu.addItem(item)
    }

    @objc private func quickTopUp() { store.quickTopUp() }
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
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
    }
}
