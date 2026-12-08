import AppKit
import BrimCore
import Carbon.HIToolbox
import Foundation
import Observation

// MARK: - Actions

/// A user-assignable global shortcut.
enum GlobalHotkeyAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case togglePopover
    case toggleTopUp
    case toggleDischarge
    case openDashboard

    var id: String { rawValue }

    /// Stable Carbon identifier for this action, used in `EventHotKeyID`.
    var hotkeyID: UInt32 {
        switch self {
        case .togglePopover: 1
        case .toggleTopUp: 2
        case .toggleDischarge: 3
        case .openDashboard: 4
        }
    }

    /// Sensible starting shortcut, pre-filled but **disabled** until the user
    /// opts in from Settings → Shortcuts.
    var defaultBinding: HotkeyBinding {
        switch self {
        case .togglePopover:
            HotkeyBinding(keyCode: HotkeyKeyCode.b,
                          carbonModifiers: HotkeyModifier.option | HotkeyModifier.command)
        case .toggleTopUp:
            HotkeyBinding(keyCode: HotkeyKeyCode.t,
                          carbonModifiers: HotkeyModifier.option | HotkeyModifier.command)
        case .toggleDischarge:
            HotkeyBinding(keyCode: HotkeyKeyCode.d,
                          carbonModifiers: HotkeyModifier.option | HotkeyModifier.command)
        case .openDashboard:
            HotkeyBinding(keyCode: HotkeyKeyCode.i,
                          carbonModifiers: HotkeyModifier.option | HotkeyModifier.command)
        }
    }

    func title(_ strings: BrimL10n) -> String {
        switch self {
        case .togglePopover: strings.t("Show Brim Panel", "显示或隐藏弹出面板")
        case .toggleTopUp: strings.t("Toggle Top Up", "切换充满")
        case .toggleDischarge: strings.t("Toggle Discharge", "切换放电")
        case .openDashboard: strings.t("Open Dashboard", "打开仪表盘")
        }
    }

    /// `UserDefaults` key for this action's binding.
    nonisolated var storageKey: String { GlobalHotkeyService.storagePrefix + rawValue }

    init?(hotkeyID: UInt32) {
        guard let match = Self.allCases.first(where: { $0.hotkeyID == hotkeyID }) else { return nil }
        self = match
    }
}

// MARK: - Modifiers

/// Carbon modifier mask helpers (`cmdKey`, `optionKey`, `controlKey`, `shiftKey`).
enum HotkeyModifier {
    static let command = UInt32(cmdKey)
    static let option = UInt32(optionKey)
    static let control = UInt32(controlKey)
    static let shift = UInt32(shiftKey)

    static let all: UInt32 = command | option | control | shift

    /// Converts AppKit modifier flags into a Carbon modifier mask.
    static func carbon(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= command }
        if flags.contains(.option) { modifiers |= option }
        if flags.contains(.control) { modifiers |= control }
        if flags.contains(.shift) { modifiers |= shift }
        return modifiers
    }

    /// Converts a Carbon modifier mask into AppKit modifier flags.
    static func flags(from carbonModifiers: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & command != 0 { flags.insert(.command) }
        if carbonModifiers & option != 0 { flags.insert(.option) }
        if carbonModifiers & control != 0 { flags.insert(.control) }
        if carbonModifiers & shift != 0 { flags.insert(.shift) }
        return flags
    }

    /// Modifier glyphs in Apple's canonical order: `⌃⌥⇧⌘`.
    static func glyphs(for carbonModifiers: UInt32) -> String {
        var glyphs = ""
        if carbonModifiers & control != 0 { glyphs += "⌃" }
        if carbonModifiers & option != 0 { glyphs += "⌥" }
        if carbonModifiers & shift != 0 { glyphs += "⇧" }
        if carbonModifiers & command != 0 { glyphs += "⌘" }
        return glyphs
    }
}

// MARK: - Key codes

/// The macOS virtual key codes Brim can display, plus their human-readable names.
enum HotkeyKeyCode {
    static let a: UInt32 = 0x00
    static let s: UInt32 = 0x01
    static let d: UInt32 = 0x02
    static let f: UInt32 = 0x03
    static let h: UInt32 = 0x04
    static let g: UInt32 = 0x05
    static let z: UInt32 = 0x06
    static let x: UInt32 = 0x07
    static let c: UInt32 = 0x08
    static let v: UInt32 = 0x09
    static let b: UInt32 = 0x0B
    static let q: UInt32 = 0x0C
    static let w: UInt32 = 0x0D
    static let e: UInt32 = 0x0E
    static let r: UInt32 = 0x0F
    static let y: UInt32 = 0x10
    static let t: UInt32 = 0x11
    static let one: UInt32 = 0x12
    static let two: UInt32 = 0x13
    static let three: UInt32 = 0x14
    static let four: UInt32 = 0x15
    static let six: UInt32 = 0x16
    static let five: UInt32 = 0x17
    static let equal: UInt32 = 0x18
    static let nine: UInt32 = 0x19
    static let seven: UInt32 = 0x1A
    static let minus: UInt32 = 0x1B
    static let eight: UInt32 = 0x1C
    static let zero: UInt32 = 0x1D
    static let o: UInt32 = 0x1F
    static let u: UInt32 = 0x20
    static let leftBracket: UInt32 = 0x21
    static let i: UInt32 = 0x22
    static let p: UInt32 = 0x23
    static let l: UInt32 = 0x25
    static let j: UInt32 = 0x26
    static let quote: UInt32 = 0x27
    static let k: UInt32 = 0x28
    static let semicolon: UInt32 = 0x29
    static let backslash: UInt32 = 0x2A
    static let comma: UInt32 = 0x2B
    static let slash: UInt32 = 0x2C
    static let n: UInt32 = 0x2D
    static let m: UInt32 = 0x2E
    static let period: UInt32 = 0x2F
    static let tab: UInt32 = 0x30
    static let space: UInt32 = 0x31
    static let grave: UInt32 = 0x32
    static let delete: UInt32 = 0x33
    static let escape: UInt32 = 0x35
    static let rightBracket: UInt32 = 0x1E
    static let returnKey: UInt32 = 0x24
    static let leftArrow: UInt32 = 0x7B
    static let rightArrow: UInt32 = 0x7C
    static let downArrow: UInt32 = 0x7D
    static let upArrow: UInt32 = 0x7E
    static let f1: UInt32 = 0x7A
    static let f2: UInt32 = 0x78
    static let f3: UInt32 = 0x63
    static let f4: UInt32 = 0x76
    static let f5: UInt32 = 0x60
    static let f6: UInt32 = 0x61
    static let f7: UInt32 = 0x62
    static let f8: UInt32 = 0x64
    static let f9: UInt32 = 0x65
    static let f10: UInt32 = 0x6D
    static let f11: UInt32 = 0x67
    static let f12: UInt32 = 0x6F

    /// Human-readable label for a virtual key code, or `nil` when unknown.
    static func name(for keyCode: UInt32) -> String? {
        names[keyCode]
    }

    /// Every supported key code, for validation and tests.
    static var supportedKeyCodes: Set<UInt32> { Set(names.keys) }

    private static let names: [UInt32: String] = {
        var names: [UInt32: String] = letters
        names.merge(digits) { current, _ in current }
        names.merge(punctuation) { current, _ in current }
        names.merge(functionKeys) { current, _ in current }
        return names
    }()

    private static let letters: [UInt32: String] = [
        a: "A", b: "B", c: "C", d: "D", e: "E", f: "F", g: "G", h: "H", i: "I",
        j: "J", k: "K", l: "L", m: "M", n: "N", o: "O", p: "P", q: "Q", r: "R",
        s: "S", t: "T", u: "U", v: "V", w: "W", x: "X", y: "Y", z: "Z",
    ]

    private static let digits: [UInt32: String] = [
        one: "1", two: "2", three: "3", four: "4", five: "5", six: "6",
        seven: "7", eight: "8", nine: "9", zero: "0",
    ]

    private static let punctuation: [UInt32: String] = [
        equal: "=", minus: "-", leftBracket: "[", rightBracket: "]", quote: "'",
        semicolon: ";", backslash: "\\", comma: ",", slash: "/", period: ".", grave: "`",
        tab: "⇥", space: "Space", delete: "⌫", escape: "⎋", returnKey: "↩",
        leftArrow: "←", rightArrow: "→", downArrow: "↓", upArrow: "↑",
    ]

    private static let functionKeys: [UInt32: String] = [
        f1: "F1", f2: "F2", f3: "F3", f4: "F4", f5: "F5", f6: "F6",
        f7: "F7", f8: "F8", f9: "F9", f10: "F10", f11: "F11", f12: "F12",
    ]
}

// MARK: - Binding

/// A single global shortcut: a virtual key code plus a Carbon modifier mask.
struct HotkeyBinding: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var enabled: Bool

    init(keyCode: UInt32, carbonModifiers: UInt32, enabled: Bool = false) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.enabled = enabled
    }

    /// `true` when the key code is one Brim knows how to display and at least one
    /// non-shift modifier is held, so a shortcut cannot swallow plain typing.
    var isValid: Bool {
        guard HotkeyKeyCode.name(for: keyCode) != nil else { return false }
        return carbonModifiers & HotkeyModifier.all & ~HotkeyModifier.shift != 0
    }

    /// Human-readable shortcut such as `⌥⌘B` or `⌃⌥⌘T`.
    var displayString: String {
        let glyphs = HotkeyModifier.glyphs(for: carbonModifiers)
        guard let name = HotkeyKeyCode.name(for: keyCode) else {
            return glyphs.isEmpty ? "—" : glyphs
        }
        return glyphs + name
    }

    /// Builds a binding from AppKit modifiers and a virtual key code.
    static func from(
        flags: NSEvent.ModifierFlags, keyCode: UInt32, enabled: Bool = true
    ) -> HotkeyBinding {
        HotkeyBinding(
            keyCode: keyCode,
            carbonModifiers: HotkeyModifier.carbon(from: flags),
            enabled: enabled
        )
    }

    private enum CodingKeys: String, CodingKey {
        case keyCode, carbonModifiers, enabled
    }

    /// Tolerant decoding so an unknown future key never invalidates all bindings.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try container.decodeIfPresent(UInt32.self, forKey: .keyCode) ?? 0
        carbonModifiers = try container.decodeIfPresent(UInt32.self, forKey: .carbonModifiers) ?? 0
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    }
}

// MARK: - Service

/// Native Carbon global hotkey registration with no third-party dependencies.
///
/// Bindings live in `UserDefaults` under `dev.brim.hotkey.<action>` and default to
/// `enabled: false` with a sensible key combo pre-filled: Brim never takes over a
/// shortcut until the user turns it on in Settings → Shortcuts.
@MainActor
@Observable
final class GlobalHotkeyService {
    nonisolated static let storagePrefix = "dev.brim.hotkey."

    /// Four-character signature for `EventHotKeyID` (`'BRMH'`).
    nonisolated static let signature: OSType = 0x4252_4D48

    /// Current bindings, keyed by action.
    private(set) var bindings: [GlobalHotkeyAction: HotkeyBinding]

    /// Actions that failed to register because another app already owns them.
    private(set) var conflicts: Set<GlobalHotkeyAction> = []

    private enum RegistrationFailure {
        case invalidBinding
        case duplicate(GlobalHotkeyAction)
        case registration(OSStatus)
        case eventHandler(OSStatus)
    }

    /// Registration failure per action, cleared as soon as that action succeeds.
    private var registrationErrors: [GlobalHotkeyAction: RegistrationFailure] = [:]

    func registrationError(for action: GlobalHotkeyAction, strings: BrimL10n) -> String? {
        guard let failure = registrationErrors[action] else { return nil }
        let title = action.title(strings)
        switch failure {
        case .invalidBinding:
            return strings.t("\(title) needs a key plus at least one modifier.",
                             "“\(title)”需要一个按键和至少一个修饰键。")
        case .duplicate(let other):
            let duplicate = other.title(strings)
            return strings.t("\(title) uses the same shortcut as \(duplicate).",
                             "“\(title)”与“\(duplicate)”使用了同一热键。")
        case .registration(let status) where status == OSStatus(eventHotKeyExistsErr):
            return strings.t("The shortcut for \(title) is already claimed by another app. Pick a different shortcut.",
                             "“\(title)”的热键已被其他应用占用，请选择其他组合。")
        case .registration(let status):
            return strings.t("Could not register \(title) (OSStatus \(status)).",
                             "无法注册“\(title)”（OSStatus \(status)）。")
        case .eventHandler(let status):
            return strings.t("Could not listen for global shortcuts (OSStatus \(status)).",
                             "无法监听全局热键（OSStatus \(status)）。")
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let changeHandler: (@MainActor (GlobalHotkeyAction) -> Void)?
    @ObservationIgnored private var handler: (@MainActor (GlobalHotkeyAction) -> Void)?
    @ObservationIgnored private var registrations: [GlobalHotkeyAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var isEventHandlerInstalled = false

    /// - Parameters:
    ///   - defaults: Defaults suite that stores the bindings.
    ///   - changeHandler: Optional observer invoked whenever a shortcut fires.
    init(
        defaults: UserDefaults = .standard,
        changeHandler: (@MainActor (GlobalHotkeyAction) -> Void)? = nil
    ) {
        self.defaults = defaults
        self.changeHandler = changeHandler
        bindings = Self.loadBindings(from: defaults)
    }

    // MARK: Registration

    // Carbon is main-thread-only and not thread safe, so `deinit` deliberately
    // does not touch it. The owner calls `unregisterAll()` when tearing down;
    // the system also releases every hot key when the process exits.

    /// Registers every enabled binding and installs the shared Carbon handler.
    func registerAll(handler: @escaping @MainActor (GlobalHotkeyAction) -> Void) {
        self.handler = handler
        installEventHandlerIfNeeded()
        for action in GlobalHotkeyAction.allCases {
            register(action)
        }
    }

    /// Replaces the binding for one action, persisting it and re-registering.
    func update(_ binding: HotkeyBinding, for action: GlobalHotkeyAction) {
        bindings[action] = binding
        persist(binding, for: action)
        unregister(action)
        register(action)
    }

    /// Enables or disables one shortcut without touching its key combo.
    ///
    /// Enabling an action whose stored combo is unusable (for example after a
    /// damaged `UserDefaults` blob) falls back to the action's default combo.
    func setEnabled(_ enabled: Bool, for action: GlobalHotkeyAction) {
        var binding = bindings[action] ?? action.defaultBinding
        if enabled, !binding.isValid {
            binding = action.defaultBinding
            binding.enabled = true
            update(binding, for: action)
            return
        }
        guard binding.enabled != enabled else { return }
        binding.enabled = enabled
        update(binding, for: action)
    }

    /// Restores the pre-filled default combo for one action, keeping it disabled
    /// until the user turns it on again.
    func resetToDefault(_ action: GlobalHotkeyAction) {
        update(action.defaultBinding, for: action)
    }

    /// Records a shortcut captured from a key-down event, e.g. in Settings.
    ///
    /// - Returns: `false` when the event cannot be a global shortcut, such as a
    ///   bare key press with no modifier.
    @discardableResult
    func record(_ event: NSEvent, for action: GlobalHotkeyAction) -> Bool {
        let keyCode = UInt32(event.keyCode)
        let binding = HotkeyBinding.from(flags: event.modifierFlags, keyCode: keyCode, enabled: true)
        guard binding.isValid else { return false }
        update(binding, for: action)
        return true
    }

    /// Unregisters every hot key and removes the Carbon event handler.
    func unregisterAll() {
        for action in Array(registrations.keys) {
            unregister(action)
        }
        registrations.removeAll()
        conflicts.removeAll()
        registrationErrors.removeAll()
        handler = nil
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        eventHandler = nil
        isEventHandlerInstalled = false
    }

    /// Binding currently shown for an action, falling back to its default.
    func binding(for action: GlobalHotkeyAction) -> HotkeyBinding {
        bindings[action] ?? action.defaultBinding
    }

    /// `true` when the shortcut is enabled and registered successfully.
    func isRegistered(_ action: GlobalHotkeyAction) -> Bool {
        registrations[action] != nil
    }

    // MARK: Carbon plumbing

    private func register(_ action: GlobalHotkeyAction) {
        guard let binding = bindings[action], binding.enabled else { return }
        guard binding.isValid else {
            conflicts.remove(action)
            registrationErrors[action] = .invalidBinding
            return
        }
        guard registrations[action] == nil else { return }
        guard guardAgainstDuplicateBinding(action, binding) else { return }

        let hotkeyID = EventHotKeyID(signature: Self.signature, id: action.hotkeyID)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            hotkeyID,
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyNoOptions),
            &reference
        )
        guard status == noErr, let reference else {
            conflicts.insert(action)
            registrationErrors[action] = .registration(status)
            return
        }
        conflicts.remove(action)
        registrationErrors[action] = nil
        registrations[action] = reference
    }

    private func unregister(_ action: GlobalHotkeyAction) {
        guard let reference = registrations.removeValue(forKey: action) else { return }
        UnregisterEventHotKey(reference)
        conflicts.remove(action)
        registrationErrors[action] = nil
    }

    private func guardAgainstDuplicateBinding(
        _ action: GlobalHotkeyAction, _ binding: HotkeyBinding
    ) -> Bool {
        let duplicate = GlobalHotkeyAction.allCases.first { other in
            guard other != action, let otherBinding = self.bindings[other] else { return false }
            return otherBinding.enabled
                && otherBinding.keyCode == binding.keyCode
                && otherBinding.carbonModifiers == binding.carbonModifiers
        }
        guard let duplicate else { return true }
        conflicts.insert(action)
        registrationErrors[action] = .duplicate(duplicate)
        return false
    }

    private func installEventHandlerIfNeeded() {
        guard !isEventHandlerInstalled else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.eventCallback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard status == noErr else {
            eventHandler = nil
            for action in GlobalHotkeyAction.allCases {
                registrationErrors[action] = .eventHandler(status)
            }
            return
        }
        isEventHandlerInstalled = true
    }

    /// Carbon's C callback. It runs on the main thread inside AppKit's event loop.
    private static let eventCallback: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        var hotkeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotkeyID
        )
        guard status == noErr, hotkeyID.signature == signature,
              let action = GlobalHotkeyAction(hotkeyID: hotkeyID.id)
        else {
            return OSStatus(eventNotHandledErr)
        }
        let service = Unmanaged<GlobalHotkeyService>.fromOpaque(userData).takeUnretainedValue()
        MainActor.assumeIsolated {
            service.fire(action)
        }
        return noErr
    }

    private func fire(_ action: GlobalHotkeyAction) {
        let callback = handler ?? changeHandler
        callback?(action)
    }

    // MARK: Persistence

    private func persist(_ binding: HotkeyBinding, for action: GlobalHotkeyAction) {
        guard let data = try? JSONEncoder().encode(binding) else { return }
        defaults.set(data, forKey: action.storageKey)
    }

    private static func loadBindings(
        from defaults: UserDefaults
    ) -> [GlobalHotkeyAction: HotkeyBinding] {
        var result: [GlobalHotkeyAction: HotkeyBinding] = [:]
        for action in GlobalHotkeyAction.allCases {
            guard let data = defaults.data(forKey: action.storageKey),
                  let decoded = try? JSONDecoder().decode(HotkeyBinding.self, from: data)
            else {
                result[action] = action.defaultBinding
                continue
            }
            result[action] = decoded
        }
        return result
    }

    /// Removes every stored binding, restoring the pre-filled defaults.
    func resetAllBindings() {
        unregisterAll()
        for action in GlobalHotkeyAction.allCases {
            defaults.removeObject(forKey: action.storageKey)
            bindings[action] = action.defaultBinding
        }
    }
}
