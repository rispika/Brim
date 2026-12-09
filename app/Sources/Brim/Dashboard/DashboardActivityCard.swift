import BrimCore
import SwiftUI

struct DashboardActivityCard: View {
    let events: [ActivityEvent]
    let isConnected: Bool
    let isLoading: Bool
    let strings: BrimL10n
    var compact = false

    @State private var showAll = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var visibleLimit: Int { compact ? 3 : 8 }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(strings.t("Recent Activity", "近期活动"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if events.count > visibleLimit {
                    Button(showAll && !compact ? strings.t("Show Less", "收起") : strings.t("Show All", "显示全部")) {
                        if reduceMotion || compact {
                            showAll.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.24)) {
                                showAll.toggle()
                            }
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .popover(isPresented: compact ? $showAll : .constant(false)) {
                        ScrollView {
                            eventList(events[...])
                                .padding(14)
                        }
                        .frame(width: 340, height: 240)
                    }
                }
            }
            if events.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(emptyMessage)
                    if isConnected && !isLoading {
                        Text(strings.t(
                            "Limit changes, top-ups, heat protection, and calibrations will appear here.",
                            "充电上限调整、单次充满、高温保护与电池校准记录将显示在此处。"
                        ))
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            } else {
                eventList(events.prefix(showAll && !compact ? events.count : visibleLimit), compact: compact)
            }
        }
        .frame(maxHeight: compact ? .infinity : nil, alignment: .top)
        .brimGlassCard(cornerRadius: 18, horizontalPadding: 16, verticalPadding: 12)
    }

    private func eventList(_ events: ArraySlice<ActivityEvent>, compact: Bool = false) -> some View {
        VStack(spacing: 8) {
            ForEach(events) { event in
                BrimHairline()
                eventRow(event, compact: compact)
            }
        }
    }

    private var emptyMessage: String {
        if !isConnected {
            return strings.t("Connect to the Brim daemon to see recent activity.", "连接 Brim 守护进程以查看近期活动。")
        }
        if isLoading { return strings.t("Loading activity…", "正在加载活动…") }
        return strings.t("No recent events.", "暂无近期活动。")
    }

    private func eventRow(_ event: ActivityEvent, compact: Bool) -> some View {
        let date = Date(timeIntervalSince1970: TimeInterval(event.ts))
        let format = Calendar.current.isDateInToday(date)
            ? Date.FormatStyle.dateTime.hour().minute()
            : Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: event.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.localizedTitle(strings))
                    .fontWeight(.medium)
                    .lineLimit(compact ? 1 : nil)
                    .help(event.localizedTitle(strings))
                if let detail = event.localizedDetail(strings) {
                    Text(detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(compact ? 1 : 2)
                        .help(detail)
                }
            }
            Spacer(minLength: 12)
            Text(date.formatted(format.locale(strings.locale)))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize()
                .help(date.formatted(.dateTime.year().month().day().hour().minute().second()
                    .locale(strings.locale)))
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

private extension ActivityEvent {
    var symbol: String {
        switch category {
        case "limit": "battery.75percent"
        case "top_up": "arrow.up.circle"
        case "discharge": "arrow.down.circle"
        case "heat_protection": "thermometer.high"
        case "calibration": "gauge.with.dots.needle.67percent"
        case "schedule": "calendar"
        case "power_mode": "bolt"
        default: "clock"
        }
    }

    func localizedTitle(_ strings: BrimL10n) -> String {
        switch title {
        case "Charge limit changed": strings.t(title, "充电上限已更改")
        case "Charge limit temporarily disabled": strings.t(title, "充电上限已暂时停用")
        case "Charge limit restored": strings.t(title, "充电上限已恢复")
        case "One-time charge started": strings.t(title, "单次充电已开始")
        case "One-time charge cancelled": strings.t(title, "单次充电已取消")
        case "One-time charge completed": strings.t(title, "单次充电已完成")
        case "Manual discharge started": strings.t(title, "手动放电已开始")
        case "Manual discharge stopped": strings.t(title, "手动放电已停止")
        case "Automatic discharge started": strings.t(title, "自动放电已开始")
        case "Automatic discharge stopped": strings.t(title, "自动放电已停止")
        case "Heat protection activated": strings.t(title, "高温保护已启用")
        case "Heat protection released": strings.t(title, "高温保护已解除")
        case "Calibration started": strings.t(title, "电池校准已开始")
        case "Calibration phase changed": strings.t(title, "电池校准阶段已切换")
        case "Calibration failed": strings.t(title, "电池校准失败")
        case "Calibration finished": strings.t(title, "电池校准已完成")
        case "Calibration cancelled": strings.t(title, "电池校准已取消")
        case "Scheduled calibration failed": strings.t(title, "定时校准失败")
        case "Schedule rule ran": strings.t(title, "定时任务已执行")
        case "Schedule rule failed": strings.t(title, "定时任务执行失败")
        case "Power mode set": strings.t(title, "电源模式已设置")
        case "Automatic Low Power Mode enabled": strings.t(title, "已自动启用低电量模式")
        case "Automatic Low Power Mode turned off": strings.t(title, "已自动关闭低电量模式")
        default: title
        }
    }

    func localizedDetail(_ strings: BrimL10n) -> String? {
        guard let detail, !detail.isEmpty else { return nil }
        guard strings.isChinese else { return detail }
        switch category {
        case "limit":
            if let match = detail.wholeMatch(of: /(\d+)% to (\d+)%/) {
                return strings.t(detail, "\(match.1)% → \(match.2)%")
            }
            if let match = detail.wholeMatch(of: /Restores to (\d+)% at (.+)/),
               let date = settingsDaemonDate(String(match.2)) {
                let end = date.formatted(.dateTime.month().day().hour().minute().locale(strings.locale))
                return strings.t(detail, "\(end) 恢复至 \(match.1)%")
            }
        case "heat_protection":
            if let match = detail.wholeMatch(of: /Battery temperature (.+)/) {
                return strings.t(detail, "电池温度 \(match.1)")
            }
        case "discharge":
            if let match = detail.wholeMatch(of: /Target (\d+)%/) {
                return strings.t(detail, "目标电量 \(match.1)%")
            }
        case "top_up":
            if let match = detail.wholeMatch(of: /charging to the (\d+)% charge limit now, currently at (\d+)%/) {
                return strings.t(detail, "单次充电至 \(match.1)% · 当前 \(match.2)%")
            }
            if let match = detail.wholeMatch(of: /charging to 100% once, currently at (\d+)%. The (\d+)% charge limit is restored automatically afterwards/) {
                return strings.t(detail, "单次充电至 100% · 当前 \(match.1)% · 之后恢复 \(match.2)% 上限")
            }
            if let match = detail.wholeMatch(of: /Charged to (\d+)%. The (\d+)% charge limit applies again\./) {
                return strings.t(detail, "已充电至 \(match.1)% · 已恢复 \(match.2)% 上限")
            }
            if let match = detail.wholeMatch(of: /One-time charge cancelled\. The (\d+)% charge limit applies again\./) {
                return strings.t(detail, "已恢复 \(match.1)% 上限")
            }
            if let match = detail.wholeMatch(of: /One-time charge to (\d+)% cancelled: (.+)\./) {
                return "已取消充至 \(match.1)% 的一次性充电：\(match.2)"
            }
        case "calibration":
            if detail == "Start charging to full" { return strings.t(detail, "开始充满电池") }
            if let match = detail.wholeMatch(of: /Discharging to (\d+)%/) {
                return "正在放电至 \(match.1)%"
            }
            if let match = detail.wholeMatch(of: /Holding at full charge for (\d+) minutes \(ends .+\)/) {
                return "保持满电 \(match.1) 分钟"
            }
            if let match = detail.wholeMatch(of: /Discharging to restore limits to (\d+)%/) {
                return "正在放电以恢复 \(match.1)% 的充电上限"
            }
            if let match = detail.wholeMatch(of: /Calibration completed in (.+)/) {
                return "校准完成，用时 \(match.1)"
            }
            if let match = detail.wholeMatch(of: /Stopped during (\w+)/),
               let step = CalibrationStep(rawValue: String(match.1)) {
                return "已在“\(step.title(strings))”阶段停止"
            }
        case "schedule":
            if let match = detail.wholeMatch(of: /(.+) \((\w+)\)(?:: (.+))?/),
               let action = ScheduleActionType(rawValue: String(match.2)) {
                let description = "\(match.1)（\(action.settingsTitle(strings))）"
                return description + (match.3.map { "：\($0)" } ?? "")
            }
        case "power_mode":
            if let match = detail.wholeMatch(of: /(\w+) for (all|battery|ac) power/),
               let mode = PowerMode(rawValue: String(match.1)) {
                let source = switch match.2 {
                case "battery": strings.t("Battery", "电池")
                case "ac": strings.t("Adapter", "适配器")
                default: strings.t("All power sources", "所有供电来源")
                }
                return "\(source) · \(mode.title(strings))"
            }
        default:
            break
        }
        return detail
    }
}
