import BrimCore
import SwiftUI

struct CalibrationTargets {
    let threshold: Int
    let holdMinutes: Int
    let restoreLimit: Int

    init(status: CalibrationStatus? = nil, state: TelemetryState?) {
        func positive(_ value: Int?) -> Int? {
            guard let value, value > 0 else { return nil }
            return value
        }
        threshold = positive(status?.dischargeThreshold)
            ?? positive(state?.config?.calibrationDischargeThreshold)
            ?? 15
        holdMinutes = positive(status?.holdDurationMinutes)
            ?? positive(state?.config?.calibrationHoldDurationMinutes)
            ?? 120
        restoreLimit = positive(status?.restoreLimit)
            ?? positive(status?.targetPercent)
            ?? positive(state?.upperLimit)
            ?? 80
    }

    func summary(_ strings: BrimL10n) -> String {
        strings.t("\(threshold)% · \(holdMinutes)m · Limit \(restoreLimit)%",
                  "\(threshold)% · \(holdMinutes)分 · 上限\(restoreLimit)%")
    }

    func sequence(_ strings: BrimL10n) -> String {
        strings.t("→\(threshold)% → 100% (\(holdMinutes)m) → \(restoreLimit)% → Reset",
                  "→\(threshold)% → 100%（\(holdMinutes)分）→ \(restoreLimit)% → 恢复")
    }
}

enum CalibrationStep: String, CaseIterable {
    case discharge = "DischargeToThreshold"
    case charge = "ChargeToFull"
    case hold = "HoldAfterFull"
    case postHold = "DischargeAfterHold"
    case restore = "RestoreAndFinish"

    var position: Int { Self.allCases.firstIndex(of: self)! + 1 }

    var symbol: String {
        switch self {
        case .discharge: "arrow.down.circle"
        case .charge: "arrow.up.circle"
        case .hold: "clock"
        case .postHold: "arrow.down.to.line"
        case .restore: "arrow.counterclockwise"
        }
    }

    func title(_ strings: BrimL10n) -> String {
        switch self {
        case .discharge: strings.actions.discharge
        case .charge: strings.t("Charge", "充电")
        case .hold: strings.t("Hold", "保持")
        case .postHold: strings.t("Post-Hold", "再次放电")
        case .restore: strings.t("Restore", "恢复")
        }
    }

    func targetLabel(_ targets: CalibrationTargets, _ strings: BrimL10n) -> String {
        switch self {
        case .discharge: "→\(targets.threshold)%"
        case .charge: "→100%"
        case .hold: strings.t("\(targets.holdMinutes)m", "\(targets.holdMinutes)分")
        case .postHold: "→\(targets.restoreLimit)%"
        case .restore: strings.t("Reset", "原设置")
        }
    }

    func heading(_ targets: CalibrationTargets, _ strings: BrimL10n) -> String {
        switch self {
        case .discharge: strings.t("Discharge to \(targets.threshold)%", "放电至 \(targets.threshold)%")
        case .charge: strings.t("Charge to 100%", "充电至 100%")
        case .hold: strings.t("Hold for \(targets.holdMinutes) min", "满电保持 \(targets.holdMinutes) 分钟")
        case .postHold: strings.t("Return to \(targets.restoreLimit)%", "回落至 \(targets.restoreLimit)%")
        case .restore: strings.t("Restore \(targets.restoreLimit)% limit", "恢复 \(targets.restoreLimit)% 上限")
        }
    }

    func explanation(_ targets: CalibrationTargets, _ strings: BrimL10n) -> String {
        switch self {
        case .discharge:
            strings.t("Brim cuts adapter power to reach \(targets.threshold)%, then automatically starts charging to 100%.",
                      "Brim 会切断适配器供电，放电至 \(targets.threshold)% 后自动开始充至 100%。")
        case .charge:
            strings.t("Brim lifts the charge limit to reach 100%, then holds full charge for \(targets.holdMinutes) min.",
                      "Brim 会暂时解除充电上限，充至 100% 后保持 \(targets.holdMinutes) 分钟。")
        case .hold:
            strings.t("Holding 100% for \(targets.holdMinutes) min lets cell voltage stabilize before returning to \(targets.restoreLimit)%.",
                      "在 100% 保持 \(targets.holdMinutes) 分钟，让电芯电压稳定后再回落至 \(targets.restoreLimit)%。")
        case .postHold:
            strings.t("Charging pauses while the battery returns to your original \(targets.restoreLimit)% limit.",
                      "Brim 会暂停充电，让电量回落至原来的 \(targets.restoreLimit)% 上限。")
        case .restore:
            strings.t("Brim restores your \(targets.restoreLimit)% limit, adapter settings, and normal sleep behavior.",
                      "Brim 会恢复 \(targets.restoreLimit)% 上限、适配器设置和正常睡眠行为。")
        }
    }

    func help(_ targets: CalibrationTargets, _ strings: BrimL10n) -> String {
        tip(targets, strings) + "\n\n" + Self.safetyNote(strings)
    }

    func tip(_ targets: CalibrationTargets, _ strings: BrimL10n) -> String {
        let detail = explanation(targets, strings)
        switch self {
        case .discharge:
            return detail + " " + strings.t("This starts the cycle from a low charge level.", "这一步让校准周期从低电量开始。")
        case .charge:
            return detail + " " + strings.t("Reaching 100% gives the battery a full-charge reference.", "充至 100% 为电池提供满电参考。")
        case .hold, .postHold, .restore:
            return detail
        }
    }

    static func safetyNote(_ strings: BrimL10n) -> String {
        strings.t("Keep the power adapter connected. Brim prevents idle sleep during calibration. Keep the lid open unless Discharge in Clamshell Mode is enabled.",
                  "请保持适配器已连接。Brim 会在校准期间防止空闲睡眠。请保持上盖打开，除非已启用“合盖时放电”。")
    }
}

struct CalibrationPresentation {
    let status: CalibrationStatus
    let targets: CalibrationTargets
    let strings: BrimL10n

    var step: CalibrationStep? { CalibrationStep(rawValue: status.phase) }
    var failed: Bool { status.phase == "Error" }
    var paused: Bool { status.paused && !failed }

    private var charge: Int { status.chargePercent }
    private var batteryTarget: Int? {
        switch step {
        case .discharge: targets.threshold
        case .charge: 100
        case .postHold: targets.restoreLimit
        default: nil
        }
    }

    var adapterWarning: String? {
        guard !status.pluggedIn, step != nil else { return nil }
        return strings.t("Connect the power adapter and keep it plugged in.", "请连接电源适配器，并在校准期间保持连接。")
    }

    var detail: String {
        if failed {
            return strings.t("Click Cancel to safely restore your original settings.", "点击“取消”即可安全恢复原设置。")
        }
        if paused {
            return strings.t("Brim still prevents idle sleep. Click Resume to continue calibration.",
                             "暂停期间 Brim 仍会防止空闲睡眠。点击“继续”可恢复校准。")
        }
        return step?.explanation(targets, strings) ?? ""
    }

    func progress(_ remainingHoldSeconds: Int) -> String {
        if let batteryTarget { return "\(charge)% → \(batteryTarget)%" }
        switch step {
        case .hold:
            return "100% · \(holdTime(remainingHoldSeconds))"
        case .restore:
            return strings.t("Limit \(targets.restoreLimit)%", "上限 \(targets.restoreLimit)%")
        default:
            return strings.status.unknown
        }
    }

    func headline(_ remainingHoldSeconds: Int) -> String {
        if failed { return strings.t("Calibration stopped", "校准已停止") }
        let reading = progress(remainingHoldSeconds)
        if paused { return strings.t("Paused · \(reading)", "已暂停 · \(reading)") }

        switch step {
        case .discharge:
            let remaining = max(0, charge - targets.threshold)
            return strings.t("Discharging: \(reading) (\(remaining)% to go)", "正在放电：\(reading)（还剩 \(remaining)%）")
        case .charge:
            let remaining = max(0, 100 - charge)
            return strings.t("Charging: \(reading) (\(remaining)% to go)", "正在充电：\(reading)（还剩 \(remaining)%）")
        case .hold:
            let minutes = targets.holdMinutes
            let time = holdTime(remainingHoldSeconds)
            return strings.t("Holding: 100% · \(time) left / \(minutes) min", "满电保持中：100% · 剩余 \(time) / \(minutes) 分钟")
        case .postHold:
            let remaining = max(0, charge - targets.restoreLimit)
            return strings.t("Returning: \(reading) (\(remaining)% to go)", "正在回落：\(reading)（还剩 \(remaining)%）")
        case .restore:
            return strings.t("Restoring settings: \(reading)", "正在恢复原设置：\(reading)")
        default:
            return strings.status.unknown
        }
    }

    private func holdTime(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2)))
    }

    enum StepStatus {
        case complete, active, paused, pending, unknown

        func title(_ strings: BrimL10n) -> String? {
            switch self {
            case .complete: strings.t("Completed", "已完成")
            case .active: strings.t("In progress", "进行中")
            case .paused: strings.t("Paused", "已暂停")
            case .pending: strings.t("Pending", "待执行")
            case .unknown: nil
            }
        }

        var tint: Color {
            switch self {
            case .complete: .green
            case .active: .blue
            case .paused: .orange
            case .pending, .unknown: .secondary
            }
        }
    }

    func stepStatus(_ candidate: CalibrationStep) -> StepStatus {
        guard let step else { return .unknown }
        if candidate == step { return paused ? .paused : .active }
        return candidate.position < step.position ? .complete : .pending
    }
}

struct CalibrationHoldClock<Content: View>: View {
    let status: CalibrationStatus
    let updatedAt: String?
    var isVisible = true
    @ViewBuilder let content: (Int) -> Content
    @State private var receivedAt = Date.now

    var body: some View {
        Group {
            let remaining = max(0, status.remainingHoldSeconds)
            if isVisible, status.phase == CalibrationStep.hold.rawValue, !status.paused, remaining > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = Int(max(0, context.date.timeIntervalSince(receivedAt)))
                    content(max(0, remaining - elapsed))
                }
            } else {
                content(remaining)
            }
        }
        .onChange(of: updatedAt, initial: true) { receivedAt = .now }
        .onChange(of: status.remainingHoldSeconds) { receivedAt = .now }
        .onChange(of: status.paused) { receivedAt = .now }
    }
}
