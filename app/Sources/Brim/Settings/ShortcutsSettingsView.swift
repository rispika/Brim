import AppKit
import BrimCore
import SwiftUI

struct ShortcutsSettingsView: View {
    let preferences: AppPreferences
    let globalHotkeyService: GlobalHotkeyService

    @State private var recording: GlobalHotkeyAction?
    @State private var monitor: Any?
    @State private var recordingError: String?
    @State private var enableConflict: [GlobalHotkeyAction: GlobalHotkeyAction] = [:]
    @State private var shortcutsOpenFailed = false

    private var strings: BrimL10n { preferences.strings }

    var body: some View {
        Form {
            Section(strings.t("Global Hotkeys", "全局热键")) {
                ForEach(GlobalHotkeyAction.allCases) { action in hotkeyRow(action) }
            }
            shortcutsSection
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording != nil { stopRecording() }
        }
    }

    private func hotkeyRow(_ action: GlobalHotkeyAction) -> some View {
        let binding = globalHotkeyService.binding(for: action)
        let actionName = title(action)
        let isRecording = recording == action

        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent(actionName) {
                HStack(spacing: 8) {
                    Text(binding.displayString)
                        .font(.system(.callout, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))

                    Toggle(actionName, isOn: Binding(
                        get: { binding.enabled },
                        set: { enabled in
                            if enabled, let duplicate = duplicate(of: binding, excluding: action) {
                                enableConflict[action] = duplicate
                            } else {
                                enableConflict[action] = nil
                                globalHotkeyService.setEnabled(enabled, for: action)
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(isRecording)
                }
            }

            HStack {
                Spacer()
                Button(isRecording ? strings.actions.cancel : strings.t("Record Shortcut", "录制快捷键")) {
                    if isRecording { stopRecording() } else { beginRecording(action) }
                }
                .accessibilityLabel(isRecording
                    ? strings.t("Cancel Recording for \(actionName)", "取消录制\(actionName)快捷键")
                    : strings.t("Record Shortcut for \(actionName)", "录制\(actionName)快捷键"))

                Button(strings.actions.reset) {
                    if isRecording { stopRecording() }
                    enableConflict[action] = nil
                    globalHotkeyService.resetToDefault(action)
                }
                .accessibilityLabel(strings.t("Reset \(actionName)", "重置\(actionName)"))
            }

            if isRecording {
                SettingsNote(text: recordingError ?? strings.t(
                    "Press a key with Command, Option, or Control. Press Esc to cancel.",
                    "请按住 Command、Option 或 Control 并按下一个按键。按 Esc 可取消。"
                ), symbol: recordingError == nil ? "keyboard" : "exclamationmark.circle")
            }

            if let conflict = enableConflict[action], duplicate(of: binding, excluding: action) == conflict {
                SettingsNote(text: conflictMessage(conflict), symbol: "exclamationmark.circle")
            } else if binding.enabled, let error = globalHotkeyService.registrationErrors[action] {
                if let duplicate = duplicate(of: binding, excluding: action) {
                    SettingsNote(text: conflictMessage(duplicate), symbol: "exclamationmark.circle")
                } else {
                    SettingsActionError(summary: strings.t(
                        error,
                        "无法注册此热键，请尝试其他组合。"
                    ), detail: error)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func title(_ action: GlobalHotkeyAction) -> String {
        switch action {
        case .togglePopover: strings.t("Toggle Popover", "显示或隐藏弹出面板")
        case .toggleTopUp: strings.t("Toggle Top Up", "切换充满")
        case .toggleDischarge: strings.t("Toggle Discharge", "切换放电")
        case .openDashboard: strings.t("Open Dashboard", "打开仪表盘")
        }
    }

    private func conflictMessage(_ other: GlobalHotkeyAction) -> String {
        strings.t("This combination is already used by \(title(other)).", "此组合已用于\(title(other))。")
    }

    private func duplicate(of binding: HotkeyBinding, excluding action: GlobalHotkeyAction) -> GlobalHotkeyAction? {
        GlobalHotkeyAction.allCases.first { other in
            guard other != action else { return false }
            let existing = globalHotkeyService.binding(for: other)
            return existing.enabled && existing.keyCode == binding.keyCode
                && existing.carbonModifiers == binding.carbonModifiers
        }
    }

    private func beginRecording(_ action: GlobalHotkeyAction) {
        stopRecording()
        guard let window = NSApp.keyWindow else { return }
        recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window else { return event }
            if !event.isARepeat { handleKeyDown(event, for: action) }
            return nil
        }
        if monitor == nil {
            recordingError = strings.t(
                "Brim could not start recording. Cancel and try again.",
                "Brim 无法开始录制，请取消后重试。"
            )
        }
    }

    private func handleKeyDown(_ event: NSEvent, for action: GlobalHotkeyAction) {
        let modifiers = HotkeyModifier.carbon(from: event.modifierFlags)
        if UInt32(event.keyCode) == HotkeyKeyCode.escape && modifiers == 0 {
            stopRecording()
            return
        }

        let binding = HotkeyBinding.from(flags: event.modifierFlags, keyCode: UInt32(event.keyCode))
        guard binding.isValid else {
            recordingError = strings.t(
                "Use a supported key with Command, Option, or Control, optionally with Shift.",
                "请按住 Command、Option 或 Control 并按下受支持的按键，也可同时按住 Shift。"
            )
            return
        }
        if let duplicate = duplicate(of: binding, excluding: action) {
            recordingError = conflictMessage(duplicate)
            return
        }
        if globalHotkeyService.record(event, for: action) {
            enableConflict[action] = nil
            stopRecording()
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        recordingError = nil
    }

    private var shortcutsSection: some View {
        let shortcuts = [
            strings.t("Set Charge Limit", "设定充电上限"),
            strings.t("Top Up Battery", "充满电池"),
            strings.t("Cancel Top Up", "取消充满"),
            strings.t("Set Discharge", "设置放电"),
            strings.t("Set Sailing Range", "设定顺其自然区间"),
            strings.t("Set MagSafe LED", "设置 MagSafe 指示灯"),
            strings.t("Set Low Power Mode", "设置低电量模式"),
            strings.t("Set Heat Protection", "设置高温保护"),
            strings.t("Get Battery Status", "获取电池状态")
        ]

        return Section(strings.t("Apple Shortcuts", "Apple 快捷指令")) {
            Button {
                if let url = URL(string: "shortcuts://") {
                    shortcutsOpenFailed = !NSWorkspace.shared.open(url)
                }
            } label: {
                Label(strings.t("Open Shortcuts", "打开快捷指令"), systemImage: "arrow.up.forward.app")
            }

            if shortcutsOpenFailed {
                SettingsNote(text: strings.t("The Shortcuts app could not be opened.", "无法打开快捷指令 App。"),
                             symbol: "exclamationmark.circle")
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(shortcuts, id: \.self) { shortcut in
                    Label(shortcut, systemImage: "arrow.right.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 5)
        }
    }
}
