import AppKit
import BrimCore
import SwiftUI
import UniformTypeIdentifiers

/// The shareable battery report card: what people actually post in a used-Mac listing, a
/// subreddit thread, or a group chat. A 560 pt sheet previews the exact image that gets copied or
/// saved, with a light/dark certificate style and a privacy switch for the battery serial.
struct HealthShareCardSheet: View {
    let snapshot: TelemetrySnapshot?
    let strings: BrimL10n
    let temperatureUnit: TemperatureUnit

    @Environment(\.dismiss) private var dismiss
    @State private var style: CardStyle = .light
    @State private var hidesSerial = true
    @State private var notice: String?
    @State private var isWorking = false

    enum CardStyle: String, CaseIterable, Identifiable {
        case light, dark
        var id: String { rawValue }

        var scheme: ColorScheme { self == .dark ? .dark : .light }

        func label(_ strings: BrimL10n) -> String {
            switch self {
            case .light: strings.t("Light certificate", "浅色证书版")
            case .dark: strings.t("Dark glass", "深色质感版")
            }
        }
    }

    private static let cardSize = CGSize(width: 520, height: 498)

    private var battery: PowerTelemetry.Battery? { snapshot?.power?.battery }
    private var calculations: PowerTelemetry.Calculations? { snapshot?.power?.calculations }
    private var adapter: PowerTelemetry.Adapter? { snapshot?.power?.adapter }
    private var health: Int? { calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil } }

    private var machineName: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        let model = String(cString: buffer)
        let chip = ProcessInfo.processInfo.processorCount > 0 ? "Apple Silicon" : "Intel"
        return model.isEmpty ? chip : model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(strings.t("Battery Report Card", "电池体检分享卡"))
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel(strings.actions.close)
            }

            HStack(spacing: 12) {
                Picker(strings.t("Style", "样式"), selection: $style) {
                    ForEach(CardStyle.allCases) { option in
                        Text(option.label(strings)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Toggle(strings.t("Hide serial", "隐藏电池序列号"), isOn: $hidesSerial)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            ScrollView {
                cardPreview
                    .frame(width: Self.cardSize.width, height: Self.cardSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    }
                    .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)
            .scrollIndicators(.never)

            if let notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Spacer()
                if isWorking {
                    ProgressView().controlSize(.small)
                }
                Button(strings.t("Copy Image", "复制图片")) { export(copy: true) }
                    .disabled(snapshot?.power == nil || isWorking)
                Button(strings.t("Save PNG…", "保存图片…")) { export(copy: false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(snapshot?.power == nil || isWorking)
            }
        }
        .padding(18)
        .frame(width: 588)
    }

    // MARK: Card

    private var cardPreview: some View {
        HealthShareCardView(
            snapshot: snapshot,
            strings: strings,
            temperatureUnit: temperatureUnit,
            style: style,
            hidesSerial: hidesSerial,
            machineName: machineName
        )
    }

    // MARK: Export

    private func export(copy: Bool) {
        let renderer = ImageRenderer(content: cardPreview)
        renderer.scale = 3
        guard let image = renderer.cgImage else {
            notice = strings.t("Could not render the card.", "无法渲染分享卡。")
            return
        }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = Self.cardSize
        guard let data = rep.representation(using: .png, properties: [:]) else {
            notice = strings.t("Could not encode the card.", "无法编码分享卡。")
            return
        }

        if copy {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setData(data, forType: .png)
            pasteboard.setString(data.base64EncodedString(), forType: .string)
            notice = strings.t("Card copied to the clipboard.", "分享卡已复制到剪贴板。")
            return
        }

        isWorking = true
        let panel = NSSavePanel()
        panel.title = strings.t("Save Battery Report Card", "保存电池体检分享卡")
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "brim-battery-card.png"
        panel.canCreateDirectories = true
        panel.begin { response in
            isWorking = false
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                notice = strings.t("Saved to \(url.lastPathComponent).", "已保存到 \(url.lastPathComponent)。")
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}

/// The rendered card itself. Kept free of environment-dependent modifiers so
/// `ImageRenderer` produces exactly what the sheet shows.
struct HealthShareCardView: View {
    let snapshot: TelemetrySnapshot?
    let strings: BrimL10n
    let temperatureUnit: TemperatureUnit
    let style: HealthShareCardSheet.CardStyle
    let hidesSerial: Bool
    let machineName: String

    private var battery: PowerTelemetry.Battery? { snapshot?.power?.battery }
    private var calculations: PowerTelemetry.Calculations? { snapshot?.power?.calculations }
    private var adapter: PowerTelemetry.Adapter? { snapshot?.power?.adapter }
    private var health: Int? { calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil } }

    private var ink: Color { style == .dark ? Color.white : Color(red: 0.09, green: 0.11, blue: 0.14) }
    private var muted: Color { style == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.48) }
    private var accent: Color { Color(red: 0.12, green: 0.66, blue: 0.29) }

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: 16) {
                header
                healthRow
                metrics
                Spacer(minLength: 6)
                Divider().overlay(muted.opacity(0.3))
                footer
            }
            .padding(26)
        }
        .frame(width: 520, height: 498)
        .environment(\.colorScheme, style.scheme)
    }

    private var background: some View {
        ZStack {
            if style == .dark {
                LinearGradient(colors: [Color(red: 0.09, green: 0.10, blue: 0.13),
                                        Color(red: 0.04, green: 0.05, blue: 0.07)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [.white, Color(red: 0.95, green: 0.97, blue: 0.99)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                BrimGlyphMark(size: 17, accent: accent)
                Text("Brim")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ink)
                Spacer()
                Text(Date.now.formatted(.dateTime.year().month(.abbreviated).day()))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(muted)
            }
            Text(machineName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(muted)
        }
    }

    private var healthRow: some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                Circle().stroke(muted.opacity(0.22), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: Double(health ?? 0) / 100)
                    .stroke(accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(health.map { "\($0)" } ?? "—")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink)
                    Text("%")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(muted)
                }
            }
            .frame(width: 118, height: 118)

            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t("Battery health", "电池健康度"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted)
                Text(strings.t("Maximum capacity vs. design", "最大容量对比设计容量"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink)
                if let maxCap = battery?.maxCapacity, let design = battery?.designCapacity {
                    Text("\(maxCap.formatted()) / \(design.formatted()) mAh")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(muted)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var metrics: some View {
        let rows: [(String, String)] = [
            (strings.t("Cycles", "循环次数"), cycles),
            (strings.t("Cell imbalance", "电芯压差"), imbalance),
            (strings.t("Resistance", "内阻"), resistance),
            (strings.t("Self-check", "硬件自检"), selfCheck),
            (strings.t("Charger", "充电器"), charger),
            (strings.t("Cell maker", "电芯制造商"), battery?.manufacturer ?? "—"),
            (strings.t("Serial", "电池序列号"), serial),
            (strings.t("Operating time", "累计通电时长"), operatingTime),
            (strings.t("Temperature range", "历史温度极值"), temperatureRange),
        ]
        return LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 22, alignment: .leading),
                GridItem(.flexible(), spacing: 22, alignment: .leading),
            ],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.0)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(muted)
                        .lineLimit(1)
                    Text(row.1)
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            BrimGlyphMark(size: 12, accent: accent)
            Text("Generated by Brim · Open Source for Mac · 100% Free")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(muted)
            Spacer(minLength: 0)
        }
    }

    private var cycles: String {
        guard let cycles = battery?.cycleCount else { return "—" }
        if let design = battery?.designCycleCount, design > 0 {
            return "\(cycles.formatted()) / \(design.formatted())"
        }
        return cycles.formatted()
    }

    private var imbalance: String {
        guard let delta = battery?.cellImbalanceMV,
              (battery?.cellVoltagesMV?.count ?? battery?.cellCount ?? 0) >= 2 else { return "—" }
        return "Δ \(delta) mV"
    }

    private var resistance: String {
        guard let value = battery?.internalResistanceMOhm, value > 0 else { return "—" }
        return "\(value) mΩ"
    }

    private var selfCheck: String {
        guard let battery else { return "—" }
        let faults = battery.permanentFailureStatus ?? 0
        let disc = battery.cellDisconnectCount ?? 0
        return strings.t("\(faults) faults · \(disc) disconnects", "\(faults) 故障 · \(disc) 断开")
    }

    private var charger: String {
        guard let watts = adapter?.ratedWatts else { return "—" }
        return strings.t("\(watts)W adapter", "\(watts)W 适配器")
    }

    private var serial: String {
        guard let serial = battery?.serial, !serial.isEmpty else { return "—" }
        if hidesSerial { return "••••" + serial.suffix(3) }
        return serial
    }

    private var operatingTime: String {
        guard let minutes = battery?.lifetimeOperatingMinutes, minutes > 0 else { return "—" }
        let days = Double(minutes) / 60 / 24
        return strings.t("\(minutes / 60) h · \(days.formatted(.number.precision(.fractionLength(0)))) d",
                         "\(minutes / 60) 小时 · \(days.formatted(.number.precision(.fractionLength(0)))) 天")
    }

    private var temperatureRange: String {
        guard let low = battery?.lifetimeMinTempC, let high = battery?.lifetimeMaxTempC, high > 0 else {
            return "—"
        }
        return "\(temperatureUnit.format(low)) – \(temperatureUnit.format(high))"
    }
}
