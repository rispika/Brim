import BrimCore
import SwiftUI

struct ReadyCountdown: View {
    let plan: ReadyPlan
    let pluggedIn: Bool?
    let strings: BrimL10n

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let due = plan.dueDate.formatted(.dateTime.month().day().hour().minute().locale(strings.locale))
            let status = startStatus(at: context.date)
            Text(strings.t("\(plan.target)% by \(due) · \(status)",
                           "\(due) 前充至 \(plan.target)% · \(status)"))
                .monospacedDigit()
        }
    }
}

extension ReadyCountdown {
    func startStatus(at now: Date) -> String {
        if plan.startDate <= now {
            return pluggedIn == false ? strings.t("Plug in to start", "接入电源后启动") : strings.t("Starting soon", "即将启动")
        }
        let minutes = Int(ceil(plan.startDate.timeIntervalSince(now) / 60))
        return strings.t("starts in \(minutes) min", "\(minutes) 分钟后启动")
    }
}

struct SmartStatusView: View {
    let store: BrimStore
    let state: TelemetryState
    let smart: SmartStatus
    let strings: BrimL10n
    let scheduleCalibration: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !smart.active.isEmpty || smart.paused {
                HStack {
                    Label(smart.paused ? strings.t("Profiles paused", "情景已暂停") : smart.active, systemImage: "display")
                        .foregroundStyle(.tint).lineLimit(1)
                    Spacer()
                    if state.config?.chargeOnceTarget == nil {
                        Button(smart.paused ? strings.t("Resume", "恢复") : strings.t("Pause 1 h", "暂停 1 小时")) {
                            Task { await store.smart(.init(smart.paused ? "resume" : "pause")) }
                        }
                    }
                }
            }
            if let plan = smart.plan {
                HStack {
                    ReadyCountdown(plan: plan, pluggedIn: state.pluggedIn, strings: strings)
                    Button(strings.t("Cancel", "取消")) { Task { await store.smart(.init("cancel")) } }
                }
            }
            if smart.deficit {
                let input = Int(smart.input.rounded()), load = Int(smart.load.rounded())
                Text(strings.t("Adapter \(input) W < system load \(load) W. Battery supplies the difference.",
                               "适配器 \(input) W < 系统负载 \(load) W，正在消耗电池。"))
            }
            if smart.bottleneck {
                Text(strings.t("Low PD contract. Check for a 5 A e‑marked cable or a dock port limit.",
                               "PD 协商功率偏低，请检查线材是否支持 5A e‑Marker 或扩展坞端口是否限流。"))
            }
            if smart.remind && state.statusMode != .calibrating {
                Text(strings.t("A calibration may improve the battery reading.", "校准可能有助于改善电量读数。"))
                HStack {
                    if state.capabilities.calibration {
                        Button(strings.t("Schedule calibration", "安排校准"), action: scheduleCalibration)
                    } else {
                        Text(strings.t("Consider a full charge.", "可考虑单次充满。"))
                    }
                    Button(strings.t("Remind in 7 days", "7 天后再提醒")) { Task { await store.smart(.init("snooze")) } }
                }
            }
            DisclosureGroup(strings.t("Why this charging state?", "为什么是这个充电状态？")) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(explanation)
                    if state.chargeControlMode == .native {
                        Text(strings.t("macOS 27 applies native limits asynchronously. Allow 1–2 minutes for the reading to change.",
                                       "macOS 27 异步应用原生上限，读数可能需要 1–2 分钟才会变化。"))
                    }
                    if state.config?.disableChargingPreSleep == true {
                        Text(strings.t("Before lid sleep Brim pauses charging because it cannot monitor the limit while asleep.",
                                       "合盖睡眠时无法持续监控上限，因此 Brim 会在睡眠前暂停充电。"))
                    }
                }.foregroundStyle(.secondary)
            }
        }
        .controlSize(.small).font(.caption).padding(.horizontal, 6).fixedSize(horizontal: false, vertical: true)
    }

    private var explanation: String {
        let power = store.snapshot?.power
        let mode = state.displayStatusMode(battery: power?.battery, hasCalibration: store.snapshot?.activeCalibration != nil)
        if state.chargeControlMode == .native, state.upperLimit < 100,
           mode == .holding || mode == .sailing || mode == .charging {
            return state.nativeStatusExplanation(mode: mode, power: power, strings: strings, includeLoadAdvice: true)
        }
        return switch state.statusMode {
        case .heatProtection: strings.t("The battery reached its heat threshold. Charging resumes after it cools.", "电池达到温度阈值，降温后将恢复充电。")
        case .charging, .topUp: strings.t("Power is available to charge the battery toward its target.", "正在使用外部电源向目标电量充电。")
        case .onBattery: strings.t("The adapter is disconnected.", "当前未连接电源。")
        case .discharging, .autoDischarging: strings.t("Adapter input is paused so the battery can discharge.", "已暂停适配器输入，正在使用电池。")
        case .calibrating: strings.t("Calibration temporarily controls charging.", "校准流程暂时接管了充电。")
        case .disabled: strings.t("The usual limit is inactive. macOS manages charging.", "常规上限未启用，由 macOS 管理充电。")
        default: strings.t("The adapter can power the Mac directly while the battery rests near its limit. “Not Charging” can be normal.",
                           "电量接近上限时，适配器可以直接为 Mac 供电，电池暂时休息。此时显示「未充电」是正常的。")
        }
    }
}
