import AppKit
import BrimCore

@main
enum BrimApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = BrimAppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
private final class BrimAppDelegate: NSObject, NSApplicationDelegate {
    private let store = BrimStore()
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(store: store)
        store.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBar?.closePanel()
        store.stop()
    }
}
