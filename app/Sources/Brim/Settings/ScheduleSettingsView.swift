import BrimCore
import SwiftUI

struct ScheduleSettingsView: View {
    let store: BrimStore
    let preferences: AppPreferences

    @State private var editor: ScheduleEditorPresentation?
    @State private var pendingDeletion: ScheduleRule?

    private var strings: BrimL10n { preferences.strings }
    private var connectionIssue: String? { store.settingsConnectionIssue(strings) }
    private var deleteTitle: String { strings.t("Delete", "删除") }

    var body: some View {
        Form {
            if let state = store.snapshot?.state, let smart = state.smart {
                SmartSections(store: store, strings: strings, state: state, smart: smart)
                    .disabled(connectionIssue != nil || store.isPerformingAction)
            }
            Section(strings.t("Schedule Rules", "定时规则")) {
                HStack {
                    Button {
                        editor = ScheduleEditorPresentation(rule: nil)
                    } label: {
                        Label(strings.t("Add Rule", "添加规则"), systemImage: "plus")
                    }
                    Spacer()
                    Button {
                        Task { await store.loadSchedules() }
                    } label: {
                        Label(strings.t("Refresh", "刷新"), systemImage: "arrow.clockwise")
                    }
                }
                .controlSize(.regular)
                .settingsGate(connectionIssue, busy: store.isPerformingAction)

                if let connectionIssue {
                    SettingsNote(text: connectionIssue, symbol: "info.circle")
                } else if store.schedules.isEmpty, !store.isPerformingAction, store.actionError == nil {
                    SettingsNote(text: strings.t("No rules yet. Add a rule to automate a battery action.",
                                                "暂无规则。添加规则可自动执行电池操作。"), symbol: "calendar")
                }

                ForEach(store.schedules) { rule in
                    ruleRow(rule)
                }

                if let error = store.actionError {
                    SettingsActionError(summary: strings.t("Could not update charging plans or schedules.", "无法更新充电计划或定时规则。"),
                                        detail: error)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: store.connection) { await store.loadSchedules() }
        .sheet(item: $editor) { presentation in
            ScheduleRuleEditor(store: store, preferences: preferences, rule: presentation.rule)
        }
        .alert(
            strings.t("Delete Rule?", "删除此规则？"),
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { rule in
            Button(deleteTitle, role: .destructive) {
                Task { await store.deleteSchedule(id: rule.id) }
            }
            Button(strings.actions.cancel, role: .cancel) {}
        } message: { rule in
            Text(strings.t("“\(rule.name)” will stop running.", "“\(rule.name)”将不再运行。"))
        }
    }

    private func ruleRow(_ rule: ScheduleRule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(rule.name)
                    .font(.headline)
                SettingsBadge(title: rule.action.settingsTitle(
                    strings, limit: rule.targetLimit, lowPowerEnabled: rule.lowPowerEnabled
                ))
            }

            Label(FriendlySchedule(cron: rule.cron)?.summary(strings) ?? rule.cron, systemImage: "clock")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let next = runDate(rule.nextRunAt) {
                LabeledContent(strings.t("Next Run", "下次运行"), value: next)
                    .font(.callout)
            }
            if let last = runDate(rule.lastRunAt) {
                LabeledContent(strings.t("Last Run", "上次运行"), value: last)
                    .font(.callout)
            }
            if let error = rule.lastError, !error.isEmpty {
                SettingsNote(text: strings.t("Last Run Error", "上次运行错误"), symbol: "exclamationmark.circle")
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 9) {
                Toggle(strings.t("Enabled", "已启用"), isOn: Binding(
                    get: { rule.enabled },
                    set: { enabled in
                        Task { await store.setScheduleEnabled(id: rule.id, enabled: enabled) }
                    }
                ))
                .toggleStyle(.switch)
                .accessibilityLabel(strings.t("Enable \(rule.name)", "启用\(rule.name)"))

                Spacer()
                Button(strings.t("Edit", "编辑")) {
                    editor = ScheduleEditorPresentation(rule: rule)
                }
                Button(deleteTitle) { pendingDeletion = rule }
            }
            .controlSize(.small)
            .settingsGate(connectionIssue, busy: store.isPerformingAction)
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func runDate(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return settingsDaemonDate(value)?.formatted(.dateTime.month().day().hour().minute()
            .locale(strings.locale)) ?? value
    }
}

private struct ScheduleEditorPresentation: Identifiable {
    let rule: ScheduleRule?
    var id: String { rule?.id ?? "" }
}

private struct FriendlySchedule {
    static let everyDay = Set(0...6)
    static let weekdays = Set(1...5)
    static let weekends = Set([0, 6])

    var days = everyDay
    var hour = 8
    var minute = 30

    init() {}

    init?(cron: String) {
        let fields = cron.split(whereSeparator: \.isWhitespace)
        guard fields.count == 5, fields[2] == "*", fields[3] == "*",
              let minute = Int(fields[0]), (0...59).contains(minute),
              let hour = Int(fields[1]), (0...23).contains(hour) else { return nil }

        var parsedDays = Set<Int>()
        if fields[4] == "*" {
            parsedDays = Self.everyDay
        } else {
            for item in fields[4].split(separator: ",", omittingEmptySubsequences: false) {
                let endpoints = item.split(separator: "-", omittingEmptySubsequences: false)
                guard endpoints.count == 1 || endpoints.count == 2,
                      let start = Int(endpoints[0]), (0...6).contains(start),
                      let finish = Int(endpoints[endpoints.count - 1]),
                      (start...6).contains(finish) else { return nil }
                parsedDays.formUnion(start...finish)
            }
        }
        guard !parsedDays.isEmpty else { return nil }
        self.days = parsedDays
        self.hour = hour
        self.minute = minute
    }

    var cron: String {
        let daysField = days == Self.everyDay ? "*" : days.sorted().map(String.init).joined(separator: ",")
        return "\(minute) \(hour) * * \(daysField)"
    }

    static func dayName(_ day: Int, strings: BrimL10n, abbreviated: Bool) -> String {
        let symbols = Calendar(identifier: .gregorian).localizedWeekdays(for: strings.locale,
                                                                        abbreviated: abbreviated)
        return symbols[day]
    }

    func summary(_ strings: BrimL10n) -> String {
        let dayLabel: String
        switch days {
        case Self.everyDay: dayLabel = strings.t("Every Day", "每天")
        case Self.weekdays: dayLabel = strings.t("Mon–Fri", "周一至周五")
        case Self.weekends: dayLabel = strings.t("Weekends", "周末")
        default:
            dayLabel = days.sorted().map { Self.dayName($0, strings: strings, abbreviated: true) }
                .joined(separator: strings.t(", ", "、"))
        }
        return "\(dayLabel) · " + String(format: "%02d:%02d", hour, minute)
    }
}

private extension Calendar {
    func localizedWeekdays(for locale: Locale, abbreviated: Bool) -> [String] {
        var calendar = self
        calendar.locale = locale
        return abbreviated ? calendar.shortWeekdaySymbols : calendar.weekdaySymbols
    }
}

extension ScheduleActionType {
    func settingsTitle(_ strings: BrimL10n, limit: Int? = nil, lowPowerEnabled: Bool? = nil) -> String {
        switch self {
        case .setLimit:
            if let limit { return strings.t("Set Limit \(limit)%", "设定上限 \(limit)%") }
            return strings.t("Set Limit", "设定上限")
        case .topUp: return strings.actions.topUpNow
        case .discharge: return strings.actions.discharge
        case .restoreLimit: return strings.t("Restore Limit", "恢复上限")
        case .calibrate: return strings.t("Calibrate", "校准")
        case .lowPowerMode:
            switch lowPowerEnabled {
            case true?: return strings.t("Low Power On", "开启低电量模式")
            case false?: return strings.t("Low Power Off", "关闭低电量模式")
            case nil: return strings.dashboard.lowPowerMode
            }
        case .unknown: return strings.t("Unknown Action", "未知操作")
        }
    }
}

private struct ScheduleRuleEditor: View {
    let store: BrimStore
    let preferences: AppPreferences
    let rule: ScheduleRule?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var schedule: FriendlySchedule
    @State private var useAdvancedCron: Bool
    @State private var rawCron: String
    @State private var action: ScheduleActionType
    @State private var limit: Int
    @State private var dischargeTarget: Int
    @State private var useDischargeTarget: Bool
    @State private var duration: Int
    @State private var useDuration: Bool
    @State private var lowPowerEnabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?

    init(store: BrimStore, preferences: AppPreferences, rule: ScheduleRule?) {
        self.store = store
        self.preferences = preferences
        self.rule = rule
        let friendly = rule.flatMap { FriendlySchedule(cron: $0.cron) }
        _name = State(initialValue: rule?.name ?? "")
        _schedule = State(initialValue: friendly ?? FriendlySchedule())
        _useAdvancedCron = State(initialValue: rule != nil && friendly == nil)
        _rawCron = State(initialValue: friendly == nil ? rule?.cron ?? "" : "")
        _action = State(initialValue: rule?.action ?? .setLimit)
        let defaultLimit = store.availableLimits.first { $0 >= 80 } ?? store.availableLimits.last ?? 80
        _limit = State(initialValue: rule?.action == .setLimit ? rule?.targetLimit ?? defaultLimit : defaultLimit)
        _dischargeTarget = State(initialValue: rule?.action == .discharge ? rule?.targetLimit ?? 50 : 50)
        _useDischargeTarget = State(initialValue: rule?.action != .discharge || rule?.targetLimit != nil)
        _duration = State(initialValue: rule?.durationMinutes ?? 60)
        _useDuration = State(initialValue: rule?.durationMinutes != nil)
        _lowPowerEnabled = State(initialValue: rule?.lowPowerEnabled ?? true)
    }

    private var strings: BrimL10n { preferences.strings }
    private var state: TelemetryState? { store.snapshot?.state }
    private var title: String { rule == nil ? strings.t("Add Rule", "添加规则") : strings.t("Edit Rule", "编辑规则") }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var expression: String {
        useAdvancedCron ? rawCron.trimmingCharacters(in: .whitespacesAndNewlines) : schedule.cron
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .accessibilityAddTraits(.isHeader)

            Form {
                Section {
                    TextField(strings.t("Rule Name", "规则名称"), text: $name)
                }
                timeSection
                actionSection
            }
            .formStyle(.grouped)
            .disabled(isSaving)

            if let validation, !trimmedName.isEmpty {
                SettingsNote(text: validation, symbol: "info.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            }
            if let saveError {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsNote(text: strings.errors.scheduleFailed, symbol: "exclamationmark.circle")
                    Text(saveError)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .help(saveError)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
            }

            HStack {
                Spacer()
                Button(strings.actions.cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(strings.actions.save, action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .settingsGate(validation, busy: isSaving || store.isPerformingAction)
            }
            .padding(20)
        }
        .frame(width: 560, height: 525)
        .interactiveDismissDisabled(isSaving)
    }

    private var timeSection: some View {
        Section(strings.t("Run Time", "运行时间")) {
            Toggle(strings.t("Advanced Cron", "高级 Cron"), isOn: Binding(
                get: { useAdvancedCron },
                set: { advanced in
                    if advanced, rawCron.isEmpty {
                        rawCron = schedule.cron
                    } else if !advanced, let friendly = FriendlySchedule(cron: rawCron) {
                        schedule = friendly
                        rawCron = ""
                    }
                    useAdvancedCron = advanced
                }
            ))

            if useAdvancedCron {
                TextField(strings.t("Cron Expression", "Cron 表达式"), text: $rawCron,
                          prompt: Text("30 8 * * 1-5"))
                    .font(.system(.body, design: .monospaced))
                SettingsNote(text: strings.t("Use five fields in order: minute, hour, day of month, month, day of week.",
                                            "依次输入五个字段：分钟、小时、日、月、星期。"))
            } else {
                HStack(spacing: 5) {
                    ForEach(0...6, id: \.self) { day in
                        let selected = schedule.days.contains(day)
                        Button {
                            if selected { schedule.days.remove(day) } else { schedule.days.insert(day) }
                        } label: {
                            Text(FriendlySchedule.dayName(day, strings: strings, abbreviated: true))
                                .font(.callout.weight(.medium))
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.borderless)
                        .padding(4)
                        .background(
                            selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                            in: Capsule()
                        )
                        .accessibilityLabel(FriendlySchedule.dayName(day, strings: strings, abbreviated: false))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                HStack(spacing: 8) {
                    Button(strings.t("Every Day", "每天")) { schedule.days = FriendlySchedule.everyDay }
                    Button(strings.t("Weekdays", "工作日")) { schedule.days = FriendlySchedule.weekdays }
                    Button(strings.t("Weekends", "周末")) { schedule.days = FriendlySchedule.weekends }
                }
                .controlSize(.regular)

                LabeledContent(strings.t("Time", "时间")) {
                    HStack(spacing: 6) {
                        timePicker(strings.t("Hour", "小时"), value: $schedule.hour, range: 0...23)
                        Text(":").accessibilityHidden(true)
                        timePicker(strings.t("Minute", "分钟"), value: $schedule.minute, range: 0...59)
                    }
                }
            }
        }
    }

    private func timePicker(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(range, id: \.self) { time in Text(String(format: "%02d", time)).tag(time) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private var actionSection: some View {
        Section(strings.t("Action", "操作")) {
            Picker(strings.t("Action", "操作"), selection: $action) {
                ForEach(ScheduleActionType.allCases.filter { $0 != .unknown || action == .unknown }, id: \.self) {
                    Text($0.settingsTitle(strings)).tag($0)
                }
            }

            if action == .setLimit {
                let limits = store.availableLimits
                if let first = limits.first, limits.count > 1 {
                    SettingsSlider(title: strings.t("Target Limit", "目标上限"),
                                   value: Double(limits.firstIndex(of: limit)
                                    ?? limits.firstIndex { $0 >= limit } ?? limits.count - 1),
                                   bounds: 0...Double(limits.count - 1), display: { "\(limits[Int($0)])%" }) {
                        limit = limits[Int($0)]
                    }
                    if !limits.contains(limit) {
                        Button(strings.t("Use \(first)%", "使用 \(first)%")) { limit = first }
                    }
                } else if let first = limits.first {
                    Button(strings.t("Use \(first)%", "使用 \(first)%")) { limit = first }
                        .disabled(limit == first)
                }
            } else if action == .discharge {
                Toggle(strings.t("Stop at a Target Level", "达到目标电量时停止"), isOn: $useDischargeTarget)
                if useDischargeTarget {
                    SettingsSlider(title: strings.t("Target Level", "目标电量"), value: Double(dischargeTarget),
                                   bounds: 0...100, display: { "\(Int($0))%" }) { dischargeTarget = Int($0) }
                }
                Toggle(strings.t("Limit Discharge Duration", "限制放电时长"), isOn: $useDuration)
                if useDuration {
                    Stepper(value: $duration, in: 1...10_080) {
                        LabeledContent(strings.t("Maximum Duration", "最长持续时间"),
                                       value: strings.t("\(duration) min", "\(duration) 分钟"))
                    }
                }
            } else if action == .lowPowerMode {
                Toggle(strings.actions.enableLowPowerMode,
                       isOn: $lowPowerEnabled)
            }
        }
    }

    private var validation: String? {
        if let issue = store.settingsConnectionIssue(strings) { return issue }
        if trimmedName.isEmpty { return strings.t("Enter a rule name.", "请输入规则名称。") }
        if trimmedName.utf8.count > 128 {
            return strings.t("The rule name must fit within 128 UTF-8 bytes.", "规则名称不能超过 128 个 UTF-8 字节。")
        }
        if useAdvancedCron {
            let fields = expression.split(whereSeparator: \.isWhitespace)
            let hasTimeZone = fields.first.map { $0.hasPrefix("CRON_TZ=") || $0.hasPrefix("TZ=") } == true
            if fields.count != (hasTimeZone ? 6 : 5) {
                return strings.t("Enter a five-field cron expression.", "请输入五字段 Cron 表达式。")
            }
        } else if schedule.days.isEmpty {
            return strings.t("Choose at least one day.", "请至少选择一天。")
        }

        switch action {
        case .setLimit:
            if store.availableLimits.isEmpty { return strings.dashboard.chargeControlUnavailable }
            if !store.availableLimits.contains(limit) {
                return strings.t("Choose a limit supported by the active backend.",
                                 "请选择当前充电后端支持的上限。")
            }
        case .topUp:
            if state?.capabilities.chargingControl != true { return strings.dashboard.chargeControlUnavailable }
        case .discharge:
            if state?.capabilities.adapterControl != true {
                return strings.t("Scheduled discharge requires independent adapter control.",
                                 "定时放电需要独立的适配器供电控制。")
            }
        case .restoreLimit:
            break
        case .calibrate:
            if state?.capabilities.calibration != true {
                return strings.t("Calibration is unavailable with the active backend.",
                                 "当前后端不支持校准。")
            }
        case .lowPowerMode:
            if (state?.lowPowerMode ?? store.lowPowerStatus)?.supported == false {
                return strings.t("Low Power Mode is unavailable on this Mac.", "此 Mac 无法使用低电量模式。")
            }
        case .unknown:
            return strings.t("Choose a supported action.", "请选择受支持的操作。")
        }
        return nil
    }

    private func save() {
        guard validation == nil, !isSaving, !store.isPerformingAction else { return }
        let savedRule = ScheduleRule(
            id: rule?.id ?? "",
            name: trimmedName,
            enabled: rule?.enabled ?? true,
            cron: expression,
            action: action,
            targetLimit: action == .setLimit ? limit : action == .discharge && useDischargeTarget ? dischargeTarget : nil,
            durationMinutes: action == .discharge && useDuration ? duration : nil,
            lowPowerEnabled: action == .lowPowerMode ? lowPowerEnabled : nil
        )

        isSaving = true
        saveError = nil
        Task {
            defer { isSaving = false }
            if await store.upsertSchedule(savedRule) != nil {
                dismiss()
            } else {
                saveError = store.actionError ?? strings.errors.scheduleFailed
            }
        }
    }
}
