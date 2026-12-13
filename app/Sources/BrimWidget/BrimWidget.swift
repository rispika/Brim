import BrimCore
import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let value: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, value: WidgetSnapshot(date: .now, charge: 72, limit: 80, plugged: true))
    }

    private func current() -> Entry {
        Entry(date: .now, value: WidgetSnapshot.sharedURL.flatMap { try? WidgetSnapshot.read(from: $0) })
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .after(Date().addingTimeInterval(900))))
    }
}

public struct BrimWidgetView: View {
    public let value: WidgetSnapshot?
    public init(value: WidgetSnapshot?) { self.value = value }
    public var body: some View {
        let strings = BrimL10n(language: .system)
        let stale = value?.isStale(at: .now) == true
        VStack(alignment: .leading, spacing: 6) {
            Label("Brim", systemImage: !stale && value?.plugged == true ? "bolt.fill" : "battery.75percent")
            if let value {
                Text("\(value.charge)%").font(.largeTitle.bold()).monospacedDigit()
                ProgressView(value: Double(value.charge), total: 100)
                Text(strings.t("Limit \(value.limit)%", "上限 \(value.limit)%"))
                if stale { Text(strings.t("Out of date · Open Brim", "数据已过期，请打开 Brim")) }
                else { Text(value.date, style: .relative).foregroundStyle(.secondary) }
            } else {
                Text(strings.t("Open Brim to sync", "打开 Brim 同步数据"))
            }
        }
        .opacity(stale ? 0.65 : 1)
        .font(.caption)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

public struct BrimWidget: Widget {
    public init() {}
    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.brim.power", provider: Provider()) { BrimWidgetView(value: $0.value) }
            .configurationDisplayName("Brim")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
