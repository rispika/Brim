import BrimCore
import Charts
import SwiftUI

extension SmartStatus {
    func insights(_ strings: BrimL10n) -> String {
        let hours = (Double(savedSeconds) / 3600).formatted(.number.precision(.fractionLength(1)))
        return strings.t("30 days · \(hours) h held at ≤90% on AC · \(heatEvents) heat interventions",
                         "近 30 天 · 插电守在 90% 以内 \(hours) 小时 · 高温保护 \(heatEvents) 次")
    }
}

struct AnnualHealth: View {
    let smart: SmartStatus
    let strings: BrimL10n
    let unit: TemperatureUnit
    let socketPath: String
    @State private var expanded = false
    @State private var days: [HealthDay]?
    @State private var failed = false
    @State private var capacity = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(smart.insights(strings), systemImage: "shield.lefthalf.filled")
                .font(.callout.weight(.medium))
            Text(strings.t("Estimated time away from >90% uses observed plugged-in holds. Actual time saved is unknown.",
                           "以插电限充维持时间估算避开 >90% 的时长，实际减少的时间无法直接测量。"))
                .foregroundStyle(.secondary).font(.caption)
            DisclosureGroup(strings.t("Yearly health trend", "年度健康趋势"), isExpanded: $expanded) {
                if expanded {
                    chart.task {
                        failed = false
                        do {
                            let archive = try await DaemonClient(socketPath: socketPath).archive()
                            let cutoff = Int(Date.now.timeIntervalSince1970) / 86400 * 86400 - 364 * 86400
                            days = archive.filter { $0.day >= cutoff }
                        } catch { failed = true }
                    }
                }
            }
        }
        .padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var chart: some View {
        if failed {
            Text(strings.t("Archive unavailable. Reopen to retry.", "归档暂不可用，请重新展开以重试。"))
        } else if let days, let latest = days.last {
            Picker(strings.t("Metric", "指标"), selection: $capacity) {
                Text(strings.t("Health %", "健康度 %")).tag(false)
                Text(strings.t("Capacity (mAh)", "最大容量 (mAh)")).tag(true)
            }.pickerStyle(.segmented).frame(maxWidth: 300)
            Chart(days.filter { (capacity ? $0.capacity : $0.health) > 0 }, id: \.day) { day in
                LineMark(x: .value("UTC", day.date), y: .value("Value", capacity ? day.capacity : day.health))
                    .symbol(.circle)
            }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 155)
            Text(strings.t("Latest day · \(latest.cycles) cycles · >90% for \(latest.highSeconds / 60) min",
                           "最近一天 · \(latest.cycles) 次循环 · >90% 停留 \(latest.highSeconds / 60) 分钟"))
                .font(.caption)
            if let temperatures = latest.temperatures(unit: unit, strings: strings) {
                Text(temperatures).font(.caption)
            }
        } else if days != nil {
            Text(strings.t("Waiting for the first sample", "等待首次采样"))
        } else { ProgressView().controlSize(.small) }
    }
}

extension HealthDay {
    func temperatures(unit: TemperatureUnit, strings: BrimL10n) -> String? {
        guard peak > 0 else { return nil }
        let values = "\(unit.format(mean)) / \(unit.format(peak))"
        return strings.t("Mean / peak \(values)", "均温 / 峰值 \(values)")
    }
}
