import AppKit
import BrimCore
import SwiftUI

@MainActor
struct OnboardingView: View {
    private enum Step: Int, CaseIterable {
        case welcome, daemon, battery, limit
    }

    private let store: BrimStore
    private let preferences: AppPreferences
    private let onComplete: () -> Void
    private let installer = DaemonInstaller()

    @State private var step: Step = .welcome
    @State private var installStatus: DaemonInstallStatus
    @State private var isInstalling = false
    @State private var awaitingConnection = false
    @State private var optimizedChargingDetected = false
    @State private var selectedLimit = 80
    @State private var isApplyingLimit = false
    @State private var notice: String?
    @State private var noticeIsError = false

    init(store: BrimStore, preferences: AppPreferences, onComplete: @escaping () -> Void) {
        self.store = store
        self.preferences = preferences
        self.onComplete = onComplete
        _installStatus = State(initialValue: installer.inspectStatus())
    }

    private var strings: BrimL10n { preferences.strings }
    private var connected: Bool { store.connection == .connected }
    private var isBusy: Bool { isInstalling || isApplyingLimit }
    private var canApplyLimit: Bool { store.availableLimits.contains(selectedLimit) && !store.isToppingUp }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            progressIndicator
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    switch step {
                    case .welcome: welcomeStep
                    case .daemon: daemonStep
                    case .battery: batteryStep
                    case .limit: limitStep
                    }
                    if let notice {
                        Text(notice)
                            .font(.callout)
                            .foregroundStyle(noticeIsError ? Color.red : Color.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            Divider()
            navigation
        }
        .padding(26)
        .frame(width: 540, height: 460)
        .onChange(of: store.connection) { _, connection in
            installStatus = installer.inspectStatus()
            if connection == .connected, awaitingConnection {
                awaitingConnection = false
                if step == .daemon { go(to: .battery) }
            }
            chooseAvailablePreset()
        }
        .onChange(of: store.availableLimits) { _, _ in chooseAvailablePreset() }
        .onChange(of: store.pendingLimit) { _, pending in
            guard isApplyingLimit, pending == nil else { return }
            finishApplyingLimit()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            installStatus = installer.inspectStatus()
            if step == .battery { checkBatterySettings() }
        }
    }

    private var progressIndicator: some View {
        HStack(spacing: 5) {
            ForEach(Step.allCases, id: \.rawValue) { item in
                Capsule()
                    .fill(item.rawValue <= step.rawValue ? Color.accentColor : Color.secondary.opacity(0.2))
                    .frame(width: item == step ? 24 : 12, height: 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t("Step \(step.rawValue + 1) of 4", "第 \(step.rawValue + 1) 步，共 4 步"))
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 15) {
            heading("battery.75percent", strings.onboarding.stepWelcomeTitle, strings.onboarding.stepWelcomeBody)
            GroupBox(strings.t("Hardware Check", "硬件检查")) {
                VStack(alignment: .leading, spacing: 9) {
                    store.connection.daemonBadge(strings: strings)
                    if let state = store.snapshot?.state {
                        Text(strings.t("Charge control uses the \(state.chargeControlMode.daemonLabel(strings: strings)) backend.",
                                       "充电控制后端为\(state.chargeControlMode.daemonLabel(strings: strings))。"))
                        let features = supportedFeatures(state)
                        if !features.isEmpty {
                            Text(features.joined(separator: strings.t(", ", "、"))).foregroundStyle(.secondary)
                        }
                    } else if installStatus.isInstalled {
                        Text(strings.t("The daemon is installed. Connect it to check your hardware.",
                                       "守护进程已安装。连接后即可检查硬件。"))
                            .foregroundStyle(.secondary)
                    } else if installStatus.bundledHelperPath != nil {
                        Text(strings.t("The Brim helper is ready to install. Hardware features appear after the daemon connects.",
                                       "Brim 助手已准备就绪。连接守护进程后将显示硬件功能。"))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(strings.t("Open a packaged copy of Brim.app to install the helper and check your hardware.",
                                       "请打开已打包的 Brim.app 以安装助手并检查硬件。"))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }

    private var daemonStep: some View {
        VStack(alignment: .leading, spacing: 15) {
            heading(
                "lock.shield",
                strings.t("Install the Brim Daemon", "安装 Brim 守护进程"),
                strings.t(
                    "Brim needs a system LaunchDaemon with administrator privileges to access SMC and PowerUIAgent. It manages charging even when Brim’s window is closed or the app isn’t running.",
                    "Brim 需要以管理员权限运行的系统守护进程（LaunchDaemon）来访问 SMC 和 PowerUIAgent。即使关闭窗口或退出 App，它也能管理充电。"
                )
            )
            GroupBox {
                DaemonServiceStatusRows(status: installStatus, strings: strings)
                    .padding(.vertical, 4)
            }
            HStack {
                Button(strings.t("Install Brim Daemon", "安装 Brim 守护进程"), action: installDaemon)
                    .disabled(isInstalling || installStatus.bundledHelperPath == nil)
                if installStatus.isInstalled && !connected && store.connection != .connecting {
                    Button(strings.actions.retry) { store.retry() }
                        .disabled(isInstalling)
                }
                if isInstalling {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(strings.t("Installing daemon", "正在安装守护进程"))
                } else {
                    store.connection.daemonBadge(strings: strings)
                }
            }
            if installStatus.bundledHelperPath == nil {
                Text(strings.t("Open a packaged copy of Brim.app to install the helper.",
                               "请打开已打包的 Brim.app 以安装助手。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var batteryStep: some View {
        VStack(alignment: .leading, spacing: 15) {
            heading(
                "battery.50percent",
                strings.t("Check Battery Settings", "检查电池设置"),
                strings.t(
                    "Optimized Battery Charging can pause charging below your chosen Brim limit. Open Battery Settings to verify the setting and turn it off if you prefer Brim to manage the limit.",
                    "优化电池充电可能会在达到 Brim 设定的上限前暂停充电。请打开电池设置确认，如希望由 Brim 管理充电上限，可关闭此功能。"
                )
            )
            Label(
                optimizedChargingDetected
                    ? strings.t("Optimized Battery Charging appears to be enabled.", "检测到可能已启用优化电池充电。")
                    : strings.t("Check Battery Settings to confirm the current state.", "请在电池设置中确认当前状态。"),
                systemImage: optimizedChargingDetected ? "exclamationmark.triangle" : "info.circle"
            )
            .foregroundStyle(optimizedChargingDetected ? Color.orange : Color.secondary)

            Button(strings.t("Open Battery Settings", "打开电池设置")) {
                guard let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension"),
                      NSWorkspace.shared.open(url) else {
                    showNotice(strings.t("Could not open Battery Settings.", "无法打开电池设置。"), isError: true)
                    return
                }
                notice = nil
            }
        }
    }

    private var limitStep: some View {
        VStack(alignment: .leading, spacing: 15) {
            heading("gauge.with.dots.needle.50percent", strings.onboarding.stepLimitTitle, strings.onboarding.stepLimitBody)
            HStack(spacing: 8) {
                presetCard(75, strings.t("Longevity", "延长寿命"))
                presetCard(80, strings.t("Balanced", "均衡"))
                presetCard(85, strings.t("Daily", "日常"))
                presetCard(90, strings.t("Travel", "旅行"))
            }
            .disabled(isApplyingLimit)
            if !connected {
                Text(strings.t("Connect the daemon to apply a charge limit.", "连接守护进程后才能应用充电上限。"))
                    .foregroundStyle(.secondary)
            } else if store.isToppingUp {
                Text(strings.t("Wait for the top-up action to finish before changing the limit.",
                               "请等待充电操作完成后再调整上限。"))
                    .foregroundStyle(.secondary)
            } else if store.availableLimits.isEmpty {
                Text(strings.dashboard.chargeControlUnavailable)
                    .foregroundStyle(.secondary)
            } else if !canApplyLimit {
                Text(strings.t("Your Mac’s charge control backend supports other limits. You can choose one later in Brim.",
                               "此 Mac 的充电控制后端支持其他上限，可稍后在 Brim 中选择。"))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 10) {
            Button(strings.actions.back) {
                if let previous = Step(rawValue: step.rawValue - 1) { go(to: previous) }
            }
            .disabled(step == .welcome || isBusy)

            Spacer()

            if isApplyingLimit {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(strings.t("Applying charge limit", "正在应用充电上限"))
            }
            Button(step == .welcome ? strings.onboarding.skipSetup : strings.actions.skip) {
                switch step {
                case .welcome, .limit: complete()
                case .daemon: go(to: .battery)
                case .battery: go(to: .limit)
                }
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)

            Button(step == .limit ? strings.actions.finish : strings.t("Next", "下一步")) {
                if let next = Step(rawValue: step.rawValue + 1) { go(to: next) }
                else { finish() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(isBusy || (step == .daemon && !connected) || (step == .limit && connected && store.isToppingUp))
        }
    }

    private func heading(_ icon: String, _ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(description)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presetCard(_ limit: Int, _ title: String) -> some View {
        let isSelected = selectedLimit == limit
        return Button {
            selectedLimit = limit
            notice = nil
        } label: {
            VStack(spacing: 5) {
                Text(limit.formatted(.percent.scale(1)))
                    .font(.title2.weight(.semibold).monospacedDigit())
                Text(title).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(isSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(connected && !store.availableLimits.contains(limit))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func supportedFeatures(_ state: TelemetryState) -> [String] {
        let capabilities = state.capabilities
        return [
            (capabilities.chargingControl, strings.dashboard.chargeControl),
            (capabilities.adapterControl, strings.t("Adapter control", "适配器控制")),
            (capabilities.sleepHooks, strings.t("Sleep hooks", "睡眠钩子")),
            (capabilities.magSafeLED, strings.t("MagSafe LED", "MagSafe 指示灯")),
            (capabilities.calibration, strings.t("Battery calibration", "电池校准")),
            (state.lowPowerMode?.supported == true, strings.dashboard.lowPowerMode),
        ].compactMap { supported, feature in supported ? feature : nil }
    }

    private func go(to destination: Step) {
        notice = nil
        step = destination
        switch destination {
        case .welcome, .daemon: installStatus = installer.inspectStatus()
        case .battery: checkBatterySettings()
        case .limit: chooseAvailablePreset()
        }
    }

    private func checkBatterySettings() {
        optimizedChargingDetected = installer.detectOptimizedBatteryChargingConflict()
    }

    private func chooseAvailablePreset() {
        guard step == .limit, connected, !isApplyingLimit, !store.availableLimits.contains(selectedLimit),
              let supported = [80, 75, 85, 90].first(where: store.availableLimits.contains)
        else { return }
        selectedLimit = supported
    }

    private func installDaemon() {
        isInstalling = true
        notice = nil
        Task {
            defer {
                installStatus = installer.inspectStatus()
                isInstalling = false
            }
            do {
                try await installer.installDaemon(allowNonRootAccess: true)
                awaitingConnection = true
                store.retry()
            } catch {
                let feedback = strings.daemonFeedback(for: error)
                showNotice(feedback.message, isError: feedback.isError)
            }
        }
    }

    private func finish() {
        guard connected, canApplyLimit, store.snapshot?.state?.upperLimit != selectedLimit else {
            complete()
            return
        }
        store.scheduleLimit(selectedLimit)
        guard store.pendingLimit == selectedLimit else {
            finishApplyingLimit()
            return
        }
        notice = nil
        isApplyingLimit = true
    }

    private func finishApplyingLimit() {
        isApplyingLimit = false
        if store.snapshot?.state?.upperLimit == selectedLimit {
            complete()
        } else {
            let detail = store.actionError.map { " " + $0 } ?? ""
            showNotice(strings.errors.chargeLimitFailed + detail, isError: true)
        }
    }

    private func complete() {
        preferences.onboardingCompleted = true
        onComplete()
    }

    private func showNotice(_ message: String, isError: Bool) {
        notice = message
        noticeIsError = isError
    }
}
