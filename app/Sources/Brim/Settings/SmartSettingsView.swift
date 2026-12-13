import BrimCore
import SwiftUI

struct ProfileRow: Identifiable {
    let id = UUID()
    var profile: PowerProfile

    var validWatts: Bool {
        profile.minWatts >= 0 && profile.maxWatts >= 0 && (profile.maxWatts == 0 || profile.maxWatts >= profile.minWatts)
    }

    init(_ value: PowerProfile) {
        profile = value.clampedBand
    }
}

extension PowerProfile {
    var maximumBand: Int { max(1, min(20, limit - 10)) }
    var clampedBand: PowerProfile {
        var copy = self
        copy.band = min(max(1, band), maximumBand)
        return copy
    }
}

struct SmartSections: View {
    let store: BrimStore
    let strings: BrimL10n
    let state: TelemetryState
    let smart: SmartStatus
    @State private var rows: [ProfileRow] = []
    @State private var reminders = SmartSettings()
    private var draft: SmartSettings {
        var settings = reminders
        settings.profiles = rows.map(\.profile)
        return settings
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows.indices.contains(index + offset) else { return }
        rows.swapAt(index, index + offset)
    }
    @State private var target = 100
    @State private var date = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 8, minute: 30),
                                                       matchingPolicy: .nextTime) ?? Date().addingTimeInterval(3600)

    var body: some View {
        let targets = state.capabilities.readyTargets(above: state.upperLimit)
        let limits = state.capabilities.profileLimits
        Section(strings.t("Ready By", "出发前充满")) {
            if let plan = smart.plan {
                ReadyCountdown(plan: plan, pluggedIn: state.pluggedIn, strings: strings)
                Button(strings.t("Cancel plan", "取消预约")) { submit(.init("cancel")) }
            } else if !targets.isEmpty {
                DatePicker(strings.t("Departure", "出发时间"), selection: $date, in: Date()...Date().addingTimeInterval(604800))
                    .environment(\.locale, strings.locale)
                Picker(strings.t("Target", "目标电量"), selection: $target) {
                    ForEach(targets, id: \.self) { Text("\($0)%").tag($0) }
                }.pickerStyle(.segmented)
                .onChange(of: targets, initial: true) { _, options in
                    if !options.contains(target), let last = options.last { target = last }
                }
                Text(strings.t("Choose a target above the limit. Keep your Mac awake and plugged in. Timing is an estimate.",
                               "目标须高于当前上限。请保持 Mac 唤醒并接通电源，启动时间为估算值。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(strings.t("Schedule top-up", "预约充电")) {
                    submit(.init("ready", date: date, target: target))
                }.disabled(!targets.contains(target))
            }
        }
        Section(strings.t("Power profiles", "电源情景")) {
            Text(strings.t("The first matching profile wins. All filled conditions must match. Keep Brim open for displays and Wi-Fi.",
                           "按顺序应用首个满足全部条件的情景。显示器和 Wi-Fi 匹配需要菜单栏应用运行。"))
                .font(.caption).foregroundStyle(.secondary)
            if state.chargeControlMode == .native {
                Text(strings.t("macOS controls the restart threshold in native mode.", "原生模式下，恢复充电的阈值由 macOS 决定。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if smart.wiFiMissing {
                Label(strings.t("SSID unavailable. Wi-Fi rules are skipped. Other rules still work.",
                                "无法读取 SSID，已跳过 Wi-Fi 条件规则，其他规则照常运行。"), systemImage: "wifi.slash")
            }
            ForEach(rows) { row in
                let profile = Binding(
                    get: { rows.first { $0.id == row.id }?.profile ?? row.profile },
                    set: { value in
                        guard let index = rows.firstIndex(where: { $0.id == row.id }) else { return }
                        rows[index].profile = value.clampedBand
                    }
                )
                DisclosureGroup {
                    ProfileFields(profile: profile, strings: strings, limits: limits)
                    if !row.validWatts {
                        Text(strings.t("Use nonnegative watts and a maximum of zero or at least the minimum.",
                                       "功率不能为负，最高功率应为 0 或不低于最低功率。")).foregroundStyle(.red)
                    }
                    HStack {
                        Button(strings.t("Move up", "上移")) { move(row.id, by: -1) }.disabled(rows.first?.id == row.id)
                        Button(strings.t("Move down", "下移")) { move(row.id, by: 1) }.disabled(rows.last?.id == row.id)
                        Spacer()
                        Button(strings.t("Remove", "删除"), role: .destructive) { rows.removeAll { $0.id == row.id } }
                    }
                } label: {
                    Toggle(isOn: profile.enabled) {
                        Text("\(row.profile.name) · \(row.profile.limit)%")
                    }
                }
            }
            Button(strings.t("Add profile", "添加情景")) {
                var profile = PowerProfile()
                profile.name = strings.t("Desk", "桌面")
                profile.displays = -2
                if !limits.contains(profile.limit), let first = limits.first { profile.limit = first }
                rows.append(ProfileRow(profile))
            }.disabled(limits.isEmpty)
        }
        Section(strings.t("Calibration suggestions", "校准建议")) {
            Stepper(strings.t("Days since full charge · \(draft.days)", "距上次满充天数 · \(draft.days)"), value: $reminders.days, in: 1...365)
            Stepper(strings.t("Drift for 30 min · \(draft.drift)%", "持续 30 分钟的偏差 · \(draft.drift)%"), value: $reminders.drift, in: 1...30)
            Button(strings.t("Save profiles and reminders", "保存情景与提醒")) { submit(.init("settings", settings: draft)) }
                .disabled(draft == smart.settings || rows.contains { !$0.validWatts } || draft.profiles.contains { !limits.contains($0.limit) || $0.name.trimmingCharacters(in: .whitespaces).isEmpty })
        }
        .onChange(of: smart.settings, initial: true) { _, settings in
            reminders = settings
            rows = settings.profiles.map(ProfileRow.init)
        }
    }

    private func submit(_ request: SmartRequest) {
        Task { await store.smart(request) }
    }
}

private struct ProfileFields: View {
    @Binding var profile: PowerProfile
    let strings: BrimL10n
    let limits: [Int]

    var body: some View {
        TextField(strings.t("Name", "名称"), text: $profile.name)
        Picker(strings.t("External displays", "外接显示器"), selection: $profile.displays) {
            Text(strings.t("Ignore", "不限")).tag(-1)
            Text(strings.t("At least one", "已外接")).tag(-2)
            ForEach(0...8, id: \.self) { Text("\($0)").tag($0) }
        }
        TextField(strings.t("Display name contains", "显示器名称包含"), text: $profile.displayName)
        TextField(strings.t("Adapter name contains", "适配器名称包含"), text: $profile.adapterName)
        TextField(strings.t("Wi-Fi SSID (optional)", "Wi-Fi SSID（可选）"), text: $profile.ssid)
        HStack {
            Text(strings.t("Watts · 0 ignores bound", "额定功率 · 0 表示不限"))
            TextField(strings.t("Min", "最低"), value: $profile.minWatts, format: .number)
            TextField(strings.t("Max", "最高"), value: $profile.maxWatts, format: .number)
        }
        if limits == Array(30...100) {
            Stepper(strings.t("Limit · \(profile.limit)%", "充电上限 · \(profile.limit)%"), value: $profile.limit, in: 30...100)
        } else {
            Picker(strings.t("Limit", "充电上限"), selection: $profile.limit) {
                ForEach(limits, id: \.self) { Text("\($0)%").tag($0) }
            }
        }
        Toggle(strings.t("Sailing", "巡航"), isOn: $profile.sailing)
        if profile.sailing {
            Stepper(strings.t("Hysteresis · \(profile.band)%", "回差 · \(profile.band)%"), value: $profile.band, in: 1...profile.maximumBand)
        }
        Toggle(strings.t("Low Power Mode on battery", "使用电池时开启低电量模式"), isOn: $profile.batterySaver)
    }
}
