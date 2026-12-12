import BrimCore
import SwiftUI

/// The popover's two context-adaptive primary actions.
///
/// *On power*: `Top Up` · `Discharge` (or `Pause Limit` on Macs without adapter control).
/// Calibration, Sailing Mode and timed pause live in the right-hand button's menu.
/// *On battery*: `Low Power Mode` · `Top Energy Users`.
///
/// Both buttons share one 1fr : 1fr grid, 32 pt tall, so Chinese and English labels fit a
/// 352 pt panel edge to edge without truncation.
struct QuickActionsBar: View {
    let actions: PopoverActions
    let state: TelemetryState
    let strings: BrimL10n
    let focusCalibration: () -> Void
    let onShowEnergyUsers: () -> Void

    @State private var confirmation = CalibrationConfirmation()
    private var store: BrimStore { actions.store }
    private var paused: Bool { state.chargeControlPaused }
    private var discharging: Bool { state.adapterEnabled == false }
    private var onBattery: Bool { state.pluggedIn == false }
    private var currentCharge: Int { state.currentCharge ?? store.snapshot?.power?.battery.systemChargePercent ?? 0 }
    private var pausedUntil: Date? { state.config?.disableUntil.flatMap(settingsDaemonDate) }
    private var calibrationTargets: CalibrationTargets { CalibrationTargets(state: state) }
    private var lowPower: LowPowerStatus? { state.lowPowerMode ?? store.lowPowerStatus }
    var sailingToggleDelta: Int? {
        guard state.smart?.active.isEmpty != false,
              state.capabilities.chargingControl, state.chargeControlMode != .native,
              state.upperLimit > 10 else { return nil }
        let currentDelta = state.config?.lowerLimitDelta ?? max(0, state.upperLimit - state.lowerLimit)
        return currentDelta > 0 ? 0 : min(5, state.upperLimit - 10)
    }

    private var canToggleSailing: Bool {
        sailingToggleDelta != nil && !actions.isBusy && !actions.hasCalibration && store.pendingLimit == nil
    }

    private var canPause: Bool {
        state.capabilities.chargingControl && !actions.hasCalibration && !actions.isBusy
            && store.pendingLimit == nil && !actions.hasChargeOnce
            && (!paused && state.upperLimit < 100 || pausedUntil != nil)
    }

    var body: some View {
        VStack(spacing: 7) {
            BrimGlassGroup(spacing: 7) {
                HStack(spacing: 7) {
                    if onBattery {
                        batteryButtons
                    } else {
                        pluggedInButtons
                    }
                }
            }
            temporaryStatus
        }
        .calibrationAlert($confirmation, strings: strings, store: store)
    }

    // MARK: Plugged in

    @ViewBuilder
    private var pluggedInButtons: some View {
        SplitActionButton(
            title: actions.isToppingUpToFull ? strings.actions.stopTopUp : strings.t("Top Up", "单次充满"),
            symbol: actions.isToppingUpToFull ? "arrow.up.circle.fill" : "bolt.fill",
            active: actions.isToppingUpToFull,
            tint: BrimPalette.charging(for: .light),
            disabled: !actions.canToggleTopUp,
            help: topUpHelp,
            primaryAction: actions.toggleTopUp
        ) {
            Button(strings.t("Charge to 100% Once", "单次充满至 100%")) {
                actions.toggleTopUp()
            }
            .monospacedDigit()
            .disabled(!actions.canStartTopUp)

            let readyTargets = state.capabilities.readyTargets(above: state.upperLimit)
            if let smart = state.smart, smart.plan != nil || !readyTargets.isEmpty {
                Divider()
                if smart.plan != nil {
                    Button(strings.t("Cancel Ready By", "取消出发前充电")) { Task { await store.smart(.init("cancel")) } }
                } else {
                    Menu(strings.t("Ready by next 08:30", "下个 08:30 前充至")) {
                        ForEach(readyTargets, id: \.self) { target in
                            Button("\(target)%") {
                                guard let date = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 8, minute: 30),
                                                                           matchingPolicy: .nextTime) else { return }
                                Task { await store.smart(.init("ready", date: date, target: target)) }
                            }
                        }
                    }
                }
            }
            if state.chargeControlMode != .native {
                let targets = [85, 90, 95].filter { $0 > state.upperLimit }
                if !targets.isEmpty {
                    Divider()
                    ForEach(targets, id: \.self) { target in
                        Button(strings.t("Charge to \(target)% Once", "单次充电至 \(target)%")) {
                            actions.chargeOnce(to: target)
                        }
                        .monospacedDigit()
                        .disabled(!actions.canStartTopUp || target <= currentCharge)
                    }
                }
            }
        }

        if state.capabilities.adapterControl {
            SplitActionButton(
                title: strings.actions.discharge,
                symbol: discharging ? "arrow.down.circle.fill" : "arrow.down.circle",
                active: discharging,
                tint: BrimPalette.discharge(for: .light),
                disabled: !actions.canToggleDischarge,
                help: dischargeHelp,
                primaryAction: actions.toggleDischarge,
                menuDisabled: !actions.canToggleDischarge && !canToggleSailing
            ) {
                secondaryActions
            }
        } else {
            SplitActionButton(
                title: strings.t("Pause Limit", "暂停限充"),
                symbol: "pause.circle",
                active: paused,
                tint: BrimPalette.sailing(for: .light),
                disabled: !canPause,
                help: pauseHelp,
                primaryAction: { pause(hours: 2) },
                menuDisabled: !canPause && !canToggleSailing
            ) {
                secondaryActions
            }
        }
    }

    @ViewBuilder
    private var secondaryActions: some View {
        if state.capabilities.calibration {
            Button(actions.hasCalibration
                   ? strings.t("Show Calibration", "查看校准进度")
                   : strings.t("Start Calibration…", "开始电池校准…")) {
                calibrateOrPause()
            }
            .disabled(!actions.hasCalibration && (actions.isBusy || store.pendingLimit != nil || paused))
            Divider()
        }
        ForEach([1, 2, 4], id: \.self) { hours in
            Button(strings.t("Pause Limit \(hours)h", "暂停限充 \(hours) 小时")) {
                pause(hours: hours)
            }
            .monospacedDigit()
            .disabled(!canPause)
        }
        if let delta = sailingToggleDelta {
            Divider()
            Button(delta == 0
                   ? strings.t("Disable Sailing Mode", "关闭巡航模式")
                   : strings.t("Enable Sailing Mode (\(delta)%)", "开启巡航模式（\(delta)% 区间）")) {
                guard canToggleSailing else { return }
                actions.clearFeedback()
                Task { await store.setLowerLimitDelta(delta) }
            }
            .disabled(!canToggleSailing)
        }
    }

    // MARK: On battery

    @ViewBuilder
    private var batteryButtons: some View {
        if let lowPower, lowPower.supported {
            SplitActionButton(
                title: strings.dashboard.lowPowerMode,
                symbol: lowPower.active ? "leaf.fill" : "leaf",
                active: lowPower.active,
                tint: BrimPalette.discharge(for: .light),
                disabled: actions.isBusy,
                help: lowPower.active ? strings.actions.disableLowPowerMode : strings.actions.enableLowPowerMode,
                primaryAction: {
                    actions.clearFeedback()
                    Task { await actions.store.setLowPowerMode(enabled: !lowPower.active) }
                }
            )
        }

        SplitActionButton(
            title: strings.t("Top Energy Users", "高耗能应用"),
            symbol: "chart.bar.fill",
            active: false,
            tint: BrimPalette.sailing(for: .light),
            disabled: false,
            help: strings.t("Show what is draining the battery right now",
                            "查看当前最耗电的应用"),
            primaryAction: { expandEnergy() }
        )
    }

    private func expandEnergy() {
        onShowEnergyUsers()
    }

    // MARK: Transient banners

    @ViewBuilder
    private var temporaryStatus: some View {
        if let pausedUntil, pausedUntil > .now {
            let end = pausedUntil.formatted(.dateTime.month(.abbreviated).day().hour().minute()
                .locale(strings.locale))
            statusRow(strings.t("Paused until \(end)", "暂停至 \(end)"), symbol: "pause.circle") {
                if let limit = state.config?.preDisableLimit, store.availableLimits.contains(limit) {
                    BrimChromeIconButton(symbol: "play", help: strings.t("Resume Charge Limit", "恢复充电上限"), size: 22) {
                        actions.clearFeedback()
                        store.scheduleLimit(limit)
                    }
                    .disabled(actions.isBusy || actions.hasCalibration || store.pendingLimit != nil)
                }
            }
        } else if let target = state.config?.chargeOnceTarget, (1..<100).contains(target) {
            statusRow(strings.t("One-time charge to \(target)%", "单次充电至 \(target)%"), symbol: "bolt") {
                BrimChromeIconButton(symbol: "xmark", help: strings.t("Cancel One-Time Charge", "取消单次充电"), size: 22) {
                    actions.cancelOneTimeCharge()
                }
                .disabled(actions.isBusy || actions.hasCalibration)
            }
        }
    }

    private func statusRow<Trailing: View>(
        _ title: String, symbol: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
            trailing()
        }
        .brimGlassCard(cornerRadius: 12, horizontalPadding: 10, verticalPadding: 5)
    }

    // MARK: Copy

    private var topUpHelp: String {
        if actions.hasCalibration {
            return strings.t("Top Up is unavailable during calibration", "校准期间无法使用单次充满")
        }
        return actions.isToppingUpToFull
            ? strings.t("Cancel the charge to 100%", "取消充满至 100%")
            : strings.t("Charge to 100% once, or pick 85% / 90% / 95% from the menu.",
                        "单次充满至 100%，或在菜单中选择 85% / 90% / 95%。")
    }

    private var pauseHelp: String {
        strings.t("Pause the charge limit for 2 hours, or pick 1 / 4 hours from the menu.",
                  "暂停充电上限 2 小时，或在菜单中选择 1 / 4 小时。")
    }

    private var dischargeHelp: String {
        if !state.capabilities.adapterControl {
            let mode = state.chargeControlMode.daemonLabel(strings: strings)
            return strings.t("Discharge is unavailable in \(mode) mode", "\(mode)模式下无法放电")
        }
        if actions.hasCalibration {
            return strings.t("Calibration is managing adapter power", "校准正在管理适配器供电")
        }
        if state.adapterEnabled == nil {
            return strings.t("Adapter state is unavailable", "无法获取适配器状态")
        }
        if !discharging, actions.hasChargeOnce {
            return strings.t("Discharge is unavailable during a one-time charge", "单次充电期间无法放电")
        }
        return discharging
            ? strings.t("Restore adapter power", "恢复适配器供电")
            : strings.t("Run on battery while plugged in", "连接电源时使用电池供电")
    }

    private func calibrateOrPause() {
        if actions.hasCalibration {
            focusCalibration()
            return
        }
        if state.capabilities.calibration {
            actions.clearFeedback()
            confirmation.request()
        } else {
            pause(hours: 2)
        }
    }

    private func pause(hours: Int) {
        guard canPause else { return }
        actions.pauseChargeLimit(hours: hours)
    }
}

// MARK: - Split action button

/// A 32 pt capsule split into a primary action and a chevron menu, in one frosted surface so the
/// two halves never drift apart. Both halves share the same active tint.
struct SplitActionButton<MenuContent: View>: View {
    let title: String
    let symbol: String
    let active: Bool
    let tint: Color
    let disabled: Bool
    let help: String
    let primaryAction: () -> Void
    @ViewBuilder let menuContent: () -> MenuContent
    var hasMenu: Bool = true
    private let menuDisabled: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    init(
        title: String, symbol: String, active: Bool, tint: Color, disabled: Bool, help: String,
        primaryAction: @escaping () -> Void, menuDisabled: Bool? = nil,
        @ViewBuilder menuContent: @escaping () -> MenuContent
    ) {
        self.title = title
        self.symbol = symbol
        self.active = active
        self.tint = tint
        self.disabled = disabled
        self.help = help
        self.primaryAction = primaryAction
        self.menuDisabled = menuDisabled ?? disabled
        self.menuContent = menuContent
    }

    /// A plain (unsegmented) button, for actions with no secondary menu.
    init(
        title: String, symbol: String, active: Bool, tint: Color, disabled: Bool, help: String,
        primaryAction: @escaping () -> Void
    ) where MenuContent == EmptyView {
        self.title = title
        self.symbol = symbol
        self.active = active
        self.tint = tint
        self.disabled = disabled
        self.help = help
        self.primaryAction = primaryAction
        self.menuDisabled = true
        self.menuContent = { EmptyView() }
        self.hasMenu = false
    }

    var body: some View {
        let cornerRadius: CGFloat = BrimGlass.controlCornerRadius
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let surfaceDisabled = disabled && menuDisabled
        let content = HStack(spacing: 0) {
            Button(action: primaryAction) {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : BrimMotion.morph, value: symbol)
                    Text(title)
                        .font(BrimText.controlTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, hasMenu ? 5 : 9)
                .padding(.trailing, hasMenu ? 1 : 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(BrimPressButtonStyle(scale: 0.97))
            .focusEffectDisabled()
            .disabled(disabled)
            .opacity(disabled && !surfaceDisabled ? 0.42 : 1)

            if hasMenu {
                Rectangle()
                    .fill(active ? Color.white.opacity(0.20) : Color.primary.opacity(0.10))
                    .frame(width: 0.5, height: 12)

                Menu {
                    menuContent()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .frame(width: 18, height: 32)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .focusEffectDisabled()
                .disabled(menuDisabled)
            }
        }
        .foregroundStyle(active ? Color.white : .primary)
        .frame(maxWidth: .infinity)
        .frame(height: 32)

        Group {
            if #available(macOS 26.0, *) {
                // `.glassEffect` samples whatever is behind it, so a faint base fill guarantees the
                // capsule keeps an edge over busy wallpapers instead of dissolving into one.
                content
                    .background {
                        shape.fill(active
                            ? tint.opacity(0.82)
                            : Color.white.opacity(colorScheme == .dark ? 0.045 : 0.34))
                            .overlay {
                                shape.fill(Color.primary.opacity(!surfaceDisabled && hovered ? 0.06 : 0))
                            }
                    }
                    .glassEffect(
                        active ? .regular.tint(tint.opacity(0.84)).interactive(!surfaceDisabled)
                               : .regular.interactive(!surfaceDisabled),
                        in: .rect(cornerRadius: cornerRadius)
                    )
            } else {
                content
                    .background {
                        ZStack {
                            if active {
                                shape.fill(tint.opacity(0.88))
                            } else {
                                shape.fill(BrimGlass.neutralFill(for: colorScheme, elevated: true))
                            }
                            shape.fill(Color.primary.opacity(!surfaceDisabled && hovered ? 0.06 : 0))
                        }
                    }
                    .overlay {
                        if !active {
                            shape.strokeBorder(BrimGlass.specularRim(for: colorScheme), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .contentShape(shape)
        .opacity(surfaceDisabled ? 0.42 : 1)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : BrimMotion.hover, value: hovered)
        .help(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

// MARK: - Compact guard status strip

/// One quiet, clickable line that appears only while a protection is switched on, replacing the
/// old row of four coloured switches. Clicking it opens the matching Settings tab.
enum ProtectionItem {
    case sailing, heat, discharge, sleep, paused
    var section: SettingsSection {
        switch self {
        case .sailing, .discharge, .paused: .charging
        case .heat, .sleep: .protection
        }
    }
}

struct ProtectionStatusStrip: View {
    let actions: PopoverActions
    let state: TelemetryState
    let strings: BrimL10n
    let onOpenSettings: (SettingsSection) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var config: DaemonConfig? { state.config }
    private var sailingDelta: Int {
        if let smart = state.smart, !smart.active.isEmpty {
            return smart.profiles?.first { $0.name == smart.active }?.sailing == true ? state.upperLimit - state.lowerLimit : 0
        }
        return config?.lowerLimitDelta ?? max(0, state.upperLimit - state.lowerLimit)
    }
    private var sailingSupported: Bool { state.capabilities.chargingControl && state.chargeControlMode != .native }
    private var heatOn: Bool { config?.heatProtectionEnabled == true }
    private var heatTriggered: Bool { state.heatProtectionActive == true || state.statusMode == .heatProtection }
    private var autoDischargeOn: Bool { config?.autoDischarge == true }
    private var sleepGuardOn: Bool { config?.disableChargingPreSleep == true }

    private var items: [(title: String, tint: Color?, item: ProtectionItem)] {
        var result: [(String, Color?, ProtectionItem)] = []
        if sailingSupported, sailingDelta > 0 {
            let lower = max(0, state.upperLimit - sailingDelta)
            result.append((strings.t("Sailing \(lower)–\(state.upperLimit)%",
                                      "巡航 \(lower)–\(state.upperLimit)%"),
                           BrimPalette.sailing(for: colorScheme), .sailing))
        }
        if heatOn {
            let threshold = config?.heatProtectionThresholdC
            let label = threshold.map { strings.t("Heat \(Int($0.rounded()))°C", "温控 \(Int($0.rounded()))°C") }
                ?? strings.t("Heat protection", "高温保护")
            result.append((label, heatTriggered ? BrimPalette.fault(for: colorScheme)
                               : BrimPalette.discharge(for: colorScheme), .heat))
        }
        if autoDischargeOn {
            result.append((strings.t("Auto discharge", "自动放电"), BrimPalette.discharge(for: colorScheme), .discharge))
        }
        if sleepGuardOn {
            result.append((strings.t("Sleep guard", "睡眠防充"), nil, .sleep))
        }
        if state.chargeControlPaused {
            result.append((strings.t("Limit paused", "限充已暂停"), nil, .paused))
        }
        return result
    }

    var body: some View {
        let items = self.items
        if !items.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(strings.t("Protecting:", "守护中："))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                ViewThatFits(in: .horizontal) {
                    protectionLabels(items, extraCount: 0)
                    if items.count > 2 {
                        protectionLabels(Array(items.prefix(2)), extraCount: items.count - 2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .brimGlassCard(cornerRadius: 10, horizontalPadding: 0, verticalPadding: 0)
        }
    }

    private func protectionLabels(_ items: [(title: String, tint: Color?, item: ProtectionItem)], extraCount: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button { onOpenSettings(item.item.section) } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(item.tint ?? Color.secondary)
                            .frame(width: 4, height: 4)
                            .accessibilityHidden(true)
                        Text(item.title)
                            .foregroundStyle(.primary.opacity(0.9))
                            .lineLimit(1)
                    }
                }
            }
            if extraCount > 0 {
                Menu("+\(extraCount)") {
                    ForEach(Array(self.items.dropFirst(items.count).enumerated()), id: \.offset) { _, item in
                        Button(item.title) { onOpenSettings(item.item.section) }
                    }
                }
                    .menuStyle(.borderlessButton)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .font(.system(size: 10.5, weight: .medium))
    }
}
