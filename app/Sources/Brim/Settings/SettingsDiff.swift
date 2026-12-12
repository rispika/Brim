import BrimCore
import Foundation

struct SettingsDiff {
    let strings: BrimL10n

    private static let labels = [
        "upperLimit": ("Charge limit", "充电上限"),
        "lowerLimit": ("Restart threshold", "恢复充电下限"),
        "noDrain": ("Prevent drain", "避免放电"),
        "heatProtectionEnabled": ("Heat protection", "高温保护"),
        "heatProtectionThresholdC": ("Heat threshold", "高温保护阈值"),
        "heatProtectionHysteresisC": ("Cooling hysteresis", "降温回差"),
        "autoDischarge": ("Automatic discharge", "自动放电"),
        "autoDischargeMinBattery": ("Discharge floor", "放电下限"),
        "lowPowerModeOnBattery": ("Low Power Mode on battery", "使用电池时开启低电量模式"),
        "lowPowerModeOnDischarge": ("Low Power Mode during discharge", "放电时开启低电量模式"),
        "lowPowerModeBelowPercent": ("Low Power Mode threshold", "低电量模式阈值"),
        "cron": ("Calibration schedule", "校准计划"),
        "rules": ("Schedules", "定时规则"),
        "profiles": ("Power profiles", "电源情景"),
        "days": ("Days since full charge", "距上次满充天数"),
        "drift": ("Charge drift", "电量偏差"),
        "notifications": ("Notifications", "通知"),
        "enabled": ("Enabled", "启用"),
        "onTopUpComplete": ("Top-up complete", "单次充电完成"),
        "onHeatProtection": ("Heat protection", "高温保护"),
        "onCalibration": ("Calibration", "校准"),
        "onSchedule": ("Schedule", "定时任务"),
        "onDaemonDisconnect": ("Daemon offline", "守护进程离线"),
        "name": ("Name", "名称"),
        "displays": ("Displays", "显示器数量"),
        "displayName": ("Display", "显示器"),
        "adapterName": ("Adapter", "适配器"),
        "minWatts": ("Minimum power", "最低功率"),
        "maxWatts": ("Maximum power", "最高功率"),
        "limit": ("Limit", "上限"),
        "band": ("Hysteresis", "回差"),
        "sailing": ("Sailing", "巡航"),
        "batterySaver": ("Low Power Mode", "低电量模式"),
        "action": ("Action", "操作"),
        "targetLimit": ("Target", "目标"),
        "durationMinutes": ("Minutes", "分钟"),
        "lowPowerEnabled": ("Low Power Mode", "低电量模式")
    ]

    func rows(_ keys: [String], from current: Data, to incoming: Data) throws -> [String] {
        guard let old = try JSONSerialization.jsonObject(with: current) as? [String: Any],
              let new = try JSONSerialization.jsonObject(with: incoming) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return keys.flatMap { key -> [String] in
            let title = label(key)
            if let before = old[key] as? [[String: Any]], let after = new[key] as? [[String: Any]] {
                let details = (0..<max(before.count, after.count)).flatMap { index in
                    changes("\(title) \(index + 1)", before.indices.contains(index) ? before[index] : [:],
                            after.indices.contains(index) ? after[index] : [:])
                }
                // Export redacts Wi-Fi conditions and rule identities may differ.
                if details.isEmpty {
                    return [title + strings.t(" · Local configuration → Imported configuration",
                                             " · 本机配置 → 导入配置")]
                }
                return details
            }
            if let before = old[key] as? [String: Any], let after = new[key] as? [String: Any] {
                return changes(title, before, after)
            }
            return ["\(title)  \(value(old[key], key)) → \(value(new[key], key))"]
        }
    }

    private func changes(_ title: String, _ before: [String: Any], _ after: [String: Any]) -> [String] {
        Set(before.keys).union(after.keys).sorted().compactMap { key in
            guard key != "id", key != "ssid" else { return nil }
            let old = value(before[key], key), new = value(after[key], key)
            guard old != new else { return nil }
            let field = key == "cron" ? strings.t("Timing", "时间") : label(key)
            return "\(title) · \(field)  \(old) → \(new)"
        }
    }

    private func label(_ key: String) -> String {
        guard let pair = Self.labels[key] else { return strings.t("Setting", "设置") }
        return strings.t(pair.0, pair.1)
    }

    private func value(_ raw: Any?, _ key: String) -> String {
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? strings.t("On", "开") : strings.t("Off", "关")
            }
            let unit: String
            switch key {
            case "heatProtectionThresholdC", "heatProtectionHysteresisC": unit = " °C"
            case "minWatts", "maxWatts": unit = " W"
            case "days", "displays", "durationMinutes": unit = ""
            default: unit = "%"
            }
            return number.stringValue + unit
        }
        guard let text = raw as? String, !text.isEmpty else { return "—" }
        if key == "action", let action = ScheduleActionType(rawValue: text) { return action.settingsTitle(strings) }
        return text
    }
}
