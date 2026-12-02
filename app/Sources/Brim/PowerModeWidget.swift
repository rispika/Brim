import BrimCore
import SwiftUI

struct PowerModeWidget: View {
    let actions: PopoverActions
    let status: LowPowerStatus
    let strings: BrimL10n

    var body: some View {
        HStack(spacing: 8) {
            Text(strings.t("Power Mode", "电源模式"))
                .font(.system(size: 12, weight: .medium))
            Spacer(minLength: 8)
            PowerModeSegments(store: actions.store, status: status, strings: strings) {
                actions.clearFeedback()
            }
            .disabled(actions.isBusy)
        }
        .brimGlassCard(horizontalPadding: 12, verticalPadding: 8)
    }
}

/// Official macOS segmented Picker — renders Apple's native Liquid Glass water-droplet selector on macOS 26+/27,
/// and native segmented control on macOS 14–15.
struct PowerModeSegments: View {
    let store: BrimStore
    let status: LowPowerStatus
    let strings: BrimL10n
    var onSelect: () -> Void = {}

    private var modes: [PowerMode] {
        status.supportsHighPower == true ? [.low, .automatic, .high] : [.low, .automatic]
    }

    private var currentMode: PowerMode {
        if let mode = status.currentMode, modes.contains(mode) { return mode }
        return status.active ? .low : .automatic
    }

    var body: some View {
        let selection = Binding<PowerMode>(
            get: { currentMode },
            set: { newMode in
                guard newMode != currentMode else { return }
                select(newMode)
            }
        )

        Picker(strings.t("Power Mode", "电源模式"), selection: selection) {
            ForEach(modes, id: \.self) { mode in
                Text(mode.title(strings))
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .disabled(!status.supported || store.isPerformingAction || store.connection != .connected)
        .accessibilityLabel(strings.t("Power mode on all power sources", "所有供电来源的电源模式"))
    }

    private func select(_ mode: PowerMode) {
        onSelect()
        Task {
            let result = if status.supportsHighPower == true {
                await store.setPowerMode(scope: "all", mode: mode)
            } else {
                await store.setLowPowerMode(scope: "all", enabled: mode == .low)
            }
            if result != nil, store.snapshot?.state?.lowPowerMode == nil {
                await store.refreshLowPowerMode()
            }
        }
    }
}

extension PowerMode {
    func title(_ strings: BrimL10n) -> String {
        switch self {
        case .low: strings.t("Low", "低功耗")
        case .automatic: strings.t("Auto", "自动")
        case .high: strings.t("High", "高性能")
        case .unknown: strings.status.unknown
        }
    }
}
