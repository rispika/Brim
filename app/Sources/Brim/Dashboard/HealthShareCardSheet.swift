import AppKit
import BrimCore
import SwiftUI
import UniformTypeIdentifiers

enum MacModelDisplayName {
    static let current = resolve(model: systemString("hw.model"), chip: systemString("machdep.cpu.brand_string"))

    static func resolve(model: String?, chip: String?) -> String {
        let chip = chip?.trimmingCharacters(in: .whitespacesAndNewlines)
        let chipName = chip.flatMap { $0.isEmpty ? nil : $0 }
        guard let model, !model.isEmpty else { return chipName ?? "Mac" }

        let configuration: (name: String, chip: String)
        switch model {
        case "MacBookAir10,1": configuration = ("MacBook Air 13\"", "M1")
        case "MacBookPro17,1": configuration = ("MacBook Pro 13\"", "M1")
        case "MacBookPro18,1", "MacBookPro18,2": configuration = ("MacBook Pro 16\"", "M1 Pro/Max")
        case "MacBookPro18,3", "MacBookPro18,4": configuration = ("MacBook Pro 14\"", "M1 Pro/Max")
        case "Mac14,2": configuration = ("MacBook Air 13\"", "M2")
        case "Mac14,15": configuration = ("MacBook Air 15\"", "M2")
        case "Mac14,7": configuration = ("MacBook Pro 13\"", "M2")
        case "Mac14,5", "Mac14,9": configuration = ("MacBook Pro 14\"", "M2 Pro/Max")
        case "Mac14,6", "Mac14,10": configuration = ("MacBook Pro 16\"", "M2 Pro/Max")
        case "Mac15,3": configuration = ("MacBook Pro 14\"", "M3")
        case "Mac15,6", "Mac15,8", "Mac15,10": configuration = ("MacBook Pro 14\"", "M3 Pro/Max")
        case "Mac15,7", "Mac15,9", "Mac15,11": configuration = ("MacBook Pro 16\"", "M3 Pro/Max")
        case "Mac15,12": configuration = ("MacBook Air 13\"", "M3")
        case "Mac15,13": configuration = ("MacBook Air 15\"", "M3")
        case "Mac16,1": configuration = ("MacBook Pro 14\"", "M4")
        case "Mac16,6", "Mac16,8": configuration = ("MacBook Pro 14\"", "M4 Pro/Max")
        case "Mac16,5", "Mac16,7": configuration = ("MacBook Pro 16\"", "M4 Pro/Max")
        case "Mac16,12": configuration = ("MacBook Air 13\"", "M4")
        case "Mac16,13": configuration = ("MacBook Air 15\"", "M4")
        case "Mac17,2": configuration = ("MacBook Pro 14\"", "M5")
        case "Mac17,3": configuration = ("MacBook Air 13\"", "M5")
        case "Mac17,4": configuration = ("MacBook Air 15\"", "M5")
        case "Mac17,7", "Mac17,9", "Mac17,11", "Mac17,13": configuration = ("MacBook Pro 14\"", "M5 Pro/Max")
        case "Mac17,6", "Mac17,8", "Mac17,10", "Mac17,12": configuration = ("MacBook Pro 16\"", "M5 Pro/Max")
        default:
            return [chipName ?? "Mac", model].compactMap { $0 }.joined(separator: " · ")
        }
        return "\(configuration.name) (\(chipName ?? configuration.chip)) · \(model)"
    }

    private static func systemString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}

enum HealthShareCardGrade {
    case excellent, good, fair, replaceSoon, unavailable

    init(health: Int?) {
        guard let health else {
            self = .unavailable
            return
        }
        switch health {
        case 90...: self = .excellent
        case 80..<90: self = .good
        case 65..<80: self = .fair
        default: self = .replaceSoon
        }
    }

    func label(_ strings: BrimL10n) -> String {
        switch self {
        case .excellent: strings.t("Excellent", "极佳")
        case .good: strings.t("Good", "良好")
        case .fair: strings.t("Fair", "一般")
        case .replaceSoon: strings.t("Replace soon", "建议更换")
        case .unavailable: strings.t("No reading yet", "暂无读数")
        }
    }

    func color(for scheme: ColorScheme) -> Color {
        switch self {
        case .excellent: BrimPalette.charging(for: scheme)
        case .good: BrimPalette.sailing(for: scheme)
        case .fair: BrimPalette.discharge(for: scheme)
        case .replaceSoon: BrimPalette.fault(for: scheme)
        case .unavailable: BrimPalette.neutral()
        }
    }
}

@MainActor
enum HealthShareCardClipboard {
    static func write(png: Data, bitmap: NSBitmapImageRep, to pasteboard: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        if let tiff = bitmap.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}

/// The shareable battery report card: what people actually post in a used-Mac listing, a
/// subreddit thread, or a group chat. A 560 pt sheet previews the exact image that gets copied or
/// saved, with a light/dark certificate style and a privacy switch for the battery serial.
struct HealthShareCardSheet: View {
    let snapshot: TelemetrySnapshot?
    let strings: BrimL10n
    let temperatureUnit: TemperatureUnit

    @Environment(\.dismiss) private var dismiss
    @State private var style: CardStyle = .light
    @State private var includeInsights = false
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

                if snapshot?.state?.smart != nil {
                    Toggle(strings.t("Insights", "护机收益"), isOn: $includeInsights).controlSize(.small)
                }
                Toggle(strings.t("Hide serial", "隐藏电池序列号"), isOn: $hidesSerial)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            ScrollView {
                cardPreview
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

    private var cardPreview: HealthShareCardView {
        HealthShareCardView(
            snapshot: snapshot,
            strings: strings,
            temperatureUnit: temperatureUnit,
            style: style,
            hidesSerial: hidesSerial,
            machineName: MacModelDisplayName.current,
            includeInsights: includeInsights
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
        rep.size = HealthShareCardView.cardSize
        guard let data = rep.representation(using: .png, properties: [:]) else {
            notice = strings.t("Could not encode the card.", "无法编码分享卡。")
            return
        }

        if copy {
            let copied = HealthShareCardClipboard.write(png: data, bitmap: rep, to: .general)
            notice = copied
                ? strings.t("Card copied to the clipboard.", "分享卡已复制到剪贴板。")
                : strings.t("Could not copy the card.", "无法复制分享卡。")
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
    static let cardSize = CGSize(width: 520, height: 464)

    let snapshot: TelemetrySnapshot?
    let strings: BrimL10n
    let temperatureUnit: TemperatureUnit
    let style: HealthShareCardSheet.CardStyle
    let hidesSerial: Bool
    let machineName: String
    var includeInsights = false

    private var battery: PowerTelemetry.Battery? { snapshot?.power?.battery }
    private var calculations: PowerTelemetry.Calculations? { snapshot?.power?.calculations }
    private var adapter: PowerTelemetry.Adapter? { snapshot?.power?.adapter }
    private var health: Int? { calculations.flatMap { $0.healthByMaxCapacity > 0 ? $0.healthByMaxCapacity : nil } }

    private var ink: Color { style == .dark ? Color.white : Color(red: 0.09, green: 0.11, blue: 0.14) }
    private var muted: Color { style == .dark ? Color.white.opacity(0.65) : Color.black.opacity(0.60) }
    private var grade: HealthShareCardGrade { HealthShareCardGrade(health: health) }
    private var accent: Color { grade.color(for: style.scheme) }
    private var brandAccent: Color { BrimPalette.charging(for: style.scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            healthRow
            metrics
            VStack(alignment: .leading, spacing: 8) {
                Divider().overlay(muted.opacity(0.3))
                footer
            }
        }
        .padding(26)
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .background { background }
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
                BrimGlyphMark(size: 17, accent: brandAccent)
                Text(strings.t("Battery Report Card", "电池体检分享卡"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ink)
                Spacer()
                Text(Date.now.formatted(.dateTime.year().month(.abbreviated).day().locale(strings.locale)))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(muted)
            }
            Text(machineName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var healthRow: some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                Circle().strokeBorder(muted.opacity(0.22), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: Double(min(health ?? 0, 100)) / 100)
                    .stroke(accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(6)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(health.map(String.init) ?? "—")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink)
                    if health != nil {
                        Text("%")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(muted)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(health.map { "\($0)%" } ?? grade.label(strings))
            }
            .frame(width: 118, height: 118)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(strings.t("Battery health", "电池健康度"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(muted)
                    gradeBadge
                }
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

    private var gradeBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(accent)
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(grade.label(strings))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(ink)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(accent.opacity(0.12), in: Capsule())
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
            (strings.t("macOS Health / Wear", "系统标称 / 损耗"), nominalHealthAndWear),
        ]
        let panel = RoundedRectangle(cornerRadius: 12)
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
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(ink.opacity(style == .dark ? 0.045 : 0.025), in: panel)
        .overlay(panel.strokeBorder(ink.opacity(0.10), lineWidth: 1))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            BrimGlyphMark(size: 12, accent: brandAccent)
            Text((includeInsights ? snapshot?.state?.smart?.insights(strings) : nil) ?? strings.t("Generated by Brim · Open Source for Mac · 100% Free",
                           "由 Brim 生成 · Mac 开源免费电池工具"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(muted)
            Spacer(minLength: 0)
        }
    }

    var nominalHealthAndWear: String {
        let nominal = calculations?.healthByNominalCapacity.flatMap { $0 > 0 ? "\($0)%" : nil }
        let wear = calculations?.wearPercent.map {
            "\($0.formatted(.number.precision(.fractionLength(1)).locale(strings.locale)))%"
        }
        switch (nominal, wear) {
        case let (nominal?, wear?): return "\(nominal) · \(wear)"
        case let (nominal?, nil): return strings.t("macOS Health \(nominal)", "系统标称 \(nominal)")
        case let (nil, wear?): return strings.t("Wear \(wear)", "损耗 \(wear)")
        case (nil, nil): return "—"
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
