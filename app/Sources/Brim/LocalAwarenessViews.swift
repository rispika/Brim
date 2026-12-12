import BrimCore
import EventKit
import SwiftUI

struct AwarenessSettings: View {
    let strings: BrimL10n
    @AppStorage(AppPreferenceKey.departures.rawValue) private var departures = false
    @AppStorage(AppPreferenceKey.keywords.rawValue) private var keywords = Departure.keywords
    @AppStorage(AppPreferenceKey.hours.rawValue) private var hours = 24
    @AppStorage(AppPreferenceKey.peripherals.rawValue) private var peripherals = false
    @AppStorage(AppPreferenceKey.peripheralThreshold.rawValue) private var threshold = 20
    @State private var denied = false
    @State private var requesting = false

    var body: some View {
        Section(strings.t("Travel suggestions", "出行建议")) {
            Toggle(strings.t("Suggest a top-up from Calendar", "根据日历建议预约充满"), isOn: Binding(
                get: { departures }, set: { enabled in
                    if !enabled { departures = false; return }
                    requesting = true
                    Task {
                        let granted = (try? await EKEventStore().requestFullAccessToEvents()) == true
                        departures = granted
                        denied = !granted
                        requesting = false
                    }
                }
            )).disabled(requesting)
            SettingsNote(text: strings.t(
                "macOS requires full access to read events. Brim only reads titles and times locally. You confirm each top-up.",
                "macOS 要求授予完整日历访问权限。Brim 仅在本机读取标题与时间，每次预约都需你确认。"))
            let access = EKEventStore.authorizationStatus(for: .event)
            if denied || access == .denied || access == .restricted || (departures && EKEventStore.authorizationStatus(for: .event) != .fullAccess) {
                SettingsNote(text: strings.t("Allow Calendars in System Settings → Privacy & Security.",
                                            "请在系统设置 → 隐私与安全性中允许访问日历。"), symbol: "calendar.badge.exclamationmark")
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    Link(strings.t("Open Calendar privacy settings", "打开日历隐私设置"), destination: url)
                }
            }
            if departures {
                TextField(strings.t("Keywords, comma separated", "关键词（逗号分隔）"), text: $keywords, axis: .vertical)
                Stepper(strings.t("Next \(hours) hours", "未来 \(hours) 小时"), value: $hours, in: 1...168)
            }
        }
        Section(strings.t("Bluetooth batteries", "蓝牙外设电量")) {
            Toggle(strings.t("Show connected accessories", "显示已连接外设"), isOn: $peripherals)
            if peripherals {
                Stepper(strings.t("Warn below \(threshold)%", "低于 \(threshold)% 时提示"), value: $threshold, in: 5...50, step: 5)
            }
        }
    }
}

private actor CalendarReader {
    private lazy var store = EKEventStore()
    func events(now: Date, hours: Int) -> [Departure] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(Double(hours) * 3600), calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard event.status != .canceled, let title = event.title, let start = event.startDate else { return nil }
            return Departure(identifier: event.calendarItemIdentifier, title: title, start: start, isAllDay: event.isAllDay)
        }
    }
}

struct DepartureCard: ViewModifier {
    let store: BrimStore
    let strings: BrimL10n
    let open: Bool
    @AppStorage(AppPreferenceKey.departures.rawValue) private var enabled = false
    @AppStorage(AppPreferenceKey.keywords.rawValue) private var keywords = Departure.keywords
    @AppStorage(AppPreferenceKey.hours.rawValue) private var hours = 24
    @State private var event: Departure?
    @State private var deadline = Date()
    @State private var revision = 0
    private let key = AppPreferenceKey.dismissedDepartures.rawValue

    private var active: Bool {
        guard enabled, open, let state = store.snapshot?.state, let smart = state.smart else { return false }
        return smart.plan == nil && state.capabilities.readyTargets(above: state.upperLimit).contains(100)
            && (state.config?.chargeOnceTarget ?? 0) == 0 && state.statusMode != .calibrating
            && state.statusMode != .disabled
    }

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            suggestion
            content
        }
        .task(id: "\(active)-\(hours)-\(keywords)-\(revision)") { await refresh() }
    }

    @ViewBuilder private var suggestion: some View {
        if active, let event {
            VStack(alignment: .leading, spacing: 6) {
                Label(event.title, systemImage: "calendar").font(.headline).lineLimit(2)
                Text(event.start.formatted(.dateTime.month().day().hour().minute().locale(strings.locale)))
                let time = deadline.formatted(.dateTime.month().day().hour().minute().locale(strings.locale))
                Text(strings.t("Ready by \(time) · 100%", "\(time) 前充至 100%")).foregroundStyle(.secondary)
                HStack {
                    Button(strings.t("Schedule top-up", "预约充满")) {
                        Task {
                            if await store.scheduleDeparture(deadline) { dismiss(event) }
                        }
                    }.buttonStyle(.borderedProminent).disabled(store.isPerformingAction)
                    Button(strings.t("Ignore event", "忽略此日程")) { dismiss(event) }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        } else {
            EmptyView()
        }
    }

    private func refresh() async {
        event = nil
        guard active else { return }
        let reader = CalendarReader()
        while !Task.isCancelled {
            let now = Date()
            let events = await reader.events(now: now, hours: hours)
            guard !Task.isCancelled else { return }
            let ignored = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            event = Departure.suggestion(events, keywords: keywords, now: now, hours: hours,
                                         ignored: ignored, limit: store.snapshot?.state?.upperLimit ?? 100,
                                         hasPlan: store.snapshot?.state?.smart?.plan != nil)
            if let event { deadline = event.readyBy(now: now) }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func dismiss(_ event: Departure) {
        let ids = UserDefaults.standard.stringArray(forKey: key) ?? []
        UserDefaults.standard.set(Array((ids + [event.id]).suffix(256)), forKey: key)
        revision += 1
    }
}

struct PeripheralSection: View {
    let strings: BrimL10n
    var visible = true
    var compact = false
    @AppStorage(AppPreferenceKey.peripherals.rawValue) private var enabled = false
    @AppStorage(AppPreferenceKey.peripheralThreshold.rawValue) private var threshold = 20
    @State private var readings: [PeripheralBattery]?
    @State private var expanded = false
    @State private var nextSample = Date.distantPast
    private var sampling: Bool { visible && (!compact || expanded) }

    var body: some View {
        if enabled {
            Group {
                if compact {
                    DisclosureGroup(isExpanded: $expanded) { rows } label: { heading }
                } else {
                    VStack(alignment: .leading, spacing: 8) { heading; rows }
                }
            }
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            .task(id: sampling) {
                guard sampling else { return }
                while !Task.isCancelled {
                    let delay = nextSample.timeIntervalSinceNow
                    if delay > 0 {
                        try? await Task.sleep(for: .seconds(min(delay, 120)))
                        guard !Task.isCancelled else { return }
                    }
                    let result = await PeripheralBattery.sample()
                    guard !Task.isCancelled else { return }
                    readings = result
                    nextSample = Date().addingTimeInterval(120)
                }
            }
        }
    }

    private var heading: some View {
        HStack {
            Label(strings.t("Accessories", "外设电量"), systemImage: "headphones").font(.headline)
            Spacer()
            if let low = readings?.filter({ $0.isLow(threshold: threshold) }).count, low > 0 {
                Label(strings.t("\(low) low", "\(low) 项低电量"), systemImage: "battery.25percent").foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var rows: some View {
        if let readings {
            if readings.isEmpty { Text(strings.t("No battery readings available", "暂无可读取的外设电量")).foregroundStyle(.secondary) }
            ForEach(readings, id: \.self) { item in
                LabeledContent(item.name + suffix(item.part)) {
                    if item.isLow(threshold: threshold) {
                        Label("\(item.percent)%", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else { Text("\(item.percent)%") }
                }.monospacedDigit()
            }
        } else { Text(strings.t("Reading batteries…", "正在读取电量…")) }
    }

    private func suffix(_ part: PeripheralBattery.Part) -> String {
        switch part {
        case .device: ""
        case .left: strings.t(" · Left", " · 左耳")
        case .right: strings.t(" · Right", " · 右耳")
        case .chargingCase: strings.t(" · Case", " · 充电盒")
        }
    }
}
