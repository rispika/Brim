import AppKit
import BrimCore
import SwiftUI

/// The three-step first-run guide from the 2.0 design: welcome + one-click authorization,
/// a gentle macOS conflict check, and a starting charge limit.
///
/// The old four-step wizard opened with LaunchDaemon/SMC/PowerUIAgent jargon in a `GroupBox`.
/// Those words still exist, but they now live behind “View technical details”, collapsed by default.
@MainActor
struct OnboardingView: View {
    private enum Step: Int, CaseIterable {
        case welcome, conflict, limit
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
    @State private var showsTechnicalDetails = false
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

    private struct Preset: Identifiable {
        let id: Int
        let limit: Int
        let symbol: String
        let title: String
        let detail: String
        let recommended: Bool
    }

    private var presets: [Preset] {
        [
            Preset(id: 75, limit: 75, symbol: "desktopcomputer",
                   title: strings.onboarding.presetDeskLabel,
                   detail: strings.onboarding.presetDeskDetail, recommended: false),
            Preset(id: 80, limit: 80, symbol: "briefcase",
                   title: strings.onboarding.presetDailyLabel,
                   detail: strings.onboarding.presetDailyDetail, recommended: true),
            Preset(id: 90, limit: 90, symbol: "airplane",
                   title: strings.onboarding.presetTravelLabel,
                   detail: strings.onboarding.presetTravelDetail, recommended: false),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            progressIndicator
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case .welcome: welcomeStep
                    case .conflict: conflictStep
                    case .limit: limitStep
                    }
                    if let notice {
                        Label(notice, systemImage: noticeIsError ? "exclamationmark.circle" : "info.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(noticeIsError ? BrimPalette.fault(for: .light) : .secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            .scrollIndicators(.never)
            BrimHairline()
            navigation
        }
        .padding(24)
        .frame(width: 540, height: 460)
        .onChange(of: store.connection) { _, connection in
            installStatus = installer.inspectStatus()
            if connection == .connected, awaitingConnection {
                awaitingConnection = false
                checkBatterySettings()
                if step == .welcome { go(to: .conflict) }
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
            if step == .conflict { checkBatterySettings() }
        }
    }

    // MARK: Step chrome

    private var progressIndicator: some View {
        HStack(spacing: 5) {
            ForEach(Step.allCases, id: \.rawValue) { item in
                Capsule()
                    .fill(item.rawValue <= step.rawValue
                        ? BrimPalette.sailing(for: .light)
                        : Color.secondary.opacity(0.20))
                    .frame(width: item == step ? 26 : 12, height: 4)
            }
            Spacer(minLength: 8)
            BrimGlyphMark(size: 15)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t("Step \(step.rawValue + 1) of 3", "第 \(step.rawValue + 1) 步，共 3 步"))
    }

    // MARK: Step 1 — welcome + authorize

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("battery.75percent", strings.onboarding.stepWelcomeTitle,
                    strings.onboarding.stepWelcomeBody)

            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(strings.onboarding.stepPermissionBody)
                        .font(.system(size: 11.5))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(BrimPalette.sailing(for: .light))
                }

                HStack(spacing: 8) {
                    Button {
                        installDaemon()
                    } label: {
                        Label(installStatus.isInstalled && connected
                              ? strings.t("Battery care is on", "电池守护已开启")
                              : strings.t("Turn On Battery Care", "开启电池守护"),
                              systemImage: installStatus.isInstalled && connected ? "checkmark" : "bolt.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isInstalling || (installStatus.isInstalled && connected)
                              || installStatus.bundledHelperPath == nil)

                    if isInstalling {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(strings.t("Authorizing", "正在授权"))
                    } else {
                        store.connection.daemonBadge(strings: strings)
                    }
                }

                if installStatus.bundledHelperPath == nil {
                    SettingsNote(text: strings.t("Open a packaged copy of Brim.app to turn on battery care.",
                                                 "请打开已打包的 Brim.app 以开启电池守护。"),
                                 symbol: "info.circle")
                }

                DisclosureGroup(isExpanded: $showsTechnicalDetails) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(strings.t(
                            "Brim installs a system LaunchDaemon (dev.brim.daemon) so it can read SMC and drive PowerUIAgent while the app is closed. It talks to the app over a local Unix socket and sends nothing off this Mac.",
                            "Brim 会安装系统守护进程（dev.brim.daemon），以便在 App 关闭时也能读取 SMC 并控制 PowerUIAgent。它通过本地 Unix 套接字与 App 通信，不会把任何数据发送出这台 Mac。"
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        DaemonServiceStatusRows(status: installStatus, strings: strings)
                    }
                    .padding(.top, 4)
                } label: {
                    Text(strings.onboarding.technicalDetails)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .brimGlassCard(horizontalPadding: 14, verticalPadding: 12)
        }
    }

    // MARK: Step 2 — conflict check

    private var conflictStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("battery.50percent", strings.onboarding.stepConflictTitle,
                    strings.onboarding.stepConflictBody)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "battery.50percent")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(BrimPalette.sailing(for: .light))
                        .frame(width: 34, height: 34)
                        .background(BrimPalette.sailing(for: .light).opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.t("Optimized Battery Charging", "优化电池充电"))
                            .font(.system(size: 12, weight: .semibold))
                        Text(optimizedChargingDetected
                             ? strings.onboarding.conflictDetected
                             : strings.onboarding.conflictUnknown)
                            .font(.system(size: 11))
                            .foregroundStyle(optimizedChargingDetected
                                ? BrimPalette.discharge(for: .light)
                                : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button(strings.onboarding.openBatterySettings) {
                        openBatterySettings()
                    }
                    .controlSize(.small)
                    .focusEffectDisabled()
                }
                ChargingConflictView(store: store, strings: strings, includeOptimized: false)
            }
            .brimGlassCard(horizontalPadding: 14, verticalPadding: 12)
        }
    }

    // MARK: Step 3 — starting limit

    private var limitStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("gauge.with.dots.needle.50percent", strings.onboarding.stepLimitTitle,
                    strings.onboarding.stepLimitBody)

            HStack(spacing: 10) {
                ForEach(presets) { preset in
                    presetCard(preset)
                }
            }
            .disabled(isApplyingLimit)

            if !connected {
                SettingsNote(text: strings.t("Turn on battery care first to apply a limit.",
                                             "请先开启电池守护，再应用充电上限。"),
                             symbol: "info.circle")
            } else if store.isToppingUp {
                SettingsNote(text: strings.t("Wait for the current charge to finish.",
                                             "请等待当前充电操作完成。"))
            } else if store.availableLimits.isEmpty {
                SettingsNote(text: strings.dashboard.chargeControlUnavailable, symbol: "info.circle")
            }
        }
    }

    private func presetCard(_ preset: Preset) -> some View {
        let isSelected = selectedLimit == preset.limit
        let supported = !connected || store.availableLimits.contains(preset.limit)
        let accent = BrimPalette.sailing(for: .light)
        return Button {
            selectedLimit = preset.limit
            notice = nil
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: preset.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : .secondary)
                    Spacer(minLength: 0)
                    if preset.recommended {
                        Text(strings.onboarding.recommended)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                }
                Text("\(preset.limit)%")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(preset.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(preset.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? accent.opacity(0.10) : BrimGlass.neutralFill(for: .light),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? accent : Color.primary.opacity(0.10),
                                  lineWidth: isSelected ? 1 : 0.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!supported)
        .opacity(supported ? 1 : 0.42)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .help(supported ? preset.detail : strings.dashboard.chargeControlUnavailable)
    }

    // MARK: Navigation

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
                case .welcome: complete()
                case .conflict: go(to: .limit)
                case .limit: complete()
                }
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)

            Button(step == .limit ? strings.t("Finish & Open Brim", "完成并打开 Brim")
                                   : strings.t("Next", "下一步")) {
                if let next = Step(rawValue: step.rawValue + 1) { go(to: next) }
                else { finish() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(isBusy || (step == .limit && connected && store.isToppingUp))
        }
    }

    private func heading(_ icon: String, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(BrimPalette.sailing(for: .light))
                .frame(width: 36, height: 36)
                .background(BrimPalette.sailing(for: .light).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Actions

    private func go(to destination: Step) {
        notice = nil
        step = destination
        switch destination {
        case .welcome: installStatus = installer.inspectStatus()
        case .conflict: checkBatterySettings()
        case .limit: chooseAvailablePreset()
        }
    }

    private func checkBatterySettings() {
        optimizedChargingDetected = installer.detectOptimizedBatteryChargingConflict()
    }

    private func openBatterySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension"),
              NSWorkspace.shared.open(url) else {
            showNotice(strings.t("Could not open Battery Settings.", "无法打开电池设置。"), isError: true)
            return
        }
        notice = nil
    }

    private func chooseAvailablePreset() {
        guard connected, !isApplyingLimit, !store.availableLimits.contains(selectedLimit),
              let supported = [80, 75, 90].first(where: store.availableLimits.contains)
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
