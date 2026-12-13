import AppKit
import BrimCore
import Observation
import SwiftUI

@MainActor
@Observable
final class EnergyMonitorViewModel {
    private let sampler = EnergySampler()
    @ObservationIgnored private var samplingTask: Task<Void, Never>?
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    private(set) var consumers: [EnergyConsumer] = []
    private(set) var quitting = Set<pid_t>()
    private(set) var isSampling = true

    deinit { samplingTask?.cancel() }

    func setActive(_ active: Bool) {
        if active {
            guard samplingTask == nil else { return }
            samplingTask = Task { [weak self, sampler, resetTask] in
                await resetTask?.value
                guard !Task.isCancelled else { return }
                _ = await sampler.sample()
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .milliseconds(2500))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    let consumers = await sampler.sample(limit: 5)
                    guard !Task.isCancelled, let self else { return }
                    self.consumers = consumers
                    self.quitting.removeAll()
                    self.isSampling = false
                }
            }
        } else {
            guard let samplingTask else { return }
            samplingTask.cancel()
            self.samplingTask = nil
            consumers = []
            quitting.removeAll()
            isSampling = true
            resetTask = Task { [sampler] in
                await samplingTask.value
                await sampler.reset()
            }
        }
    }

    func markQuitting(_ consumer: EnergyConsumer) {
        quitting.insert(consumer.pid)
    }
}

struct EnergyConsumersSection: View {
    let panelState: PanelState
    let strings: BrimL10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var monitor: EnergyMonitorViewModel { panelState.energyMonitor }
    private var expanded: Bool { panelState.isEnergyExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PopoverDisclosureButton(
                title: strings.t("Significant Energy", "高耗能应用"),
                symbol: "bolt",
                isExpanded: expanded,
                strings: strings
            ) {
                if expanded && !monitor.consumers.isEmpty {
                    Text(monitor.consumers.count, format: .number)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(strings.t("\(monitor.consumers.count) apps", "\(monitor.consumers.count) 个应用"))
                }
            } action: {
                let next = !expanded
                withAnimation(reduceMotion ? nil : BrimMotion.disclosure(expanding: next)) {
                    panelState.isEnergyExpanded = next
                }
            }

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    BrimHairline()
                    if monitor.isSampling {
                        emptyState(strings.t("Sampling running apps…", "正在采样运行中的应用…"))
                    } else if monitor.consumers.isEmpty {
                        emptyState(strings.t("No apps using significant energy", "暂无高耗能应用"))
                    } else {
                        let peak = max(monitor.consumers.first?.energyScore ?? 1, 1)
                        VStack(spacing: 6) {
                            ForEach(monitor.consumers) { consumer in
                                EnergyConsumerRow(consumer: consumer, peak: peak, strings: strings, quitting: monitor.quitting.contains(consumer.pid)) {
                                    monitor.markQuitting(consumer)
                                }
                            }
                        }
                    }
                }
                .popoverDisclosureTransition(reduceMotion: reduceMotion)
            }
        }
        .brimGlassCard(horizontalPadding: 12, verticalPadding: 8)
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .padding(.vertical, 2)
    }
}

func canQuitApplication(_ identifier: String?) -> Bool {
    guard let identifier else { return false }
    return !["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver", "com.apple.controlcenter",
             "com.apple.loginwindow", "com.apple.windowmanager", "com.apple.notificationcenterui"].contains(identifier.lowercased())
}

private struct EnergyConsumerRow: View {
    let consumer: EnergyConsumer
    let peak: Double
    let strings: BrimL10n
    let quitting: Bool
    let onQuit: () -> Void
    @State private var hovered = false

    private var application: NSRunningApplication? {
        guard let application = NSRunningApplication(processIdentifier: consumer.pid),
              !application.isTerminated, application.bundleIdentifier == consumer.bundleIdentifier else { return nil }
        return application
    }

    var body: some View {
        let runningApp = application
        let cpuPercent = consumer.cpuPercent.formatted(.number.precision(.fractionLength(1)))
        let quitHelp = strings.t("Quit \(consumer.name)", "退出 \(consumer.name)")
        let barColor: Color = consumer.cpuPercent >= 40 ? Color.orange.opacity(0.85) : Color.primary.opacity(0.50)

        HStack(spacing: 8) {
            if let icon = runningApp?.icon {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "app")
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
            }
            Text(consumer.name)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .help(consumer.name)
            Spacer(minLength: 4)
            Text("\(cpuPercent)%")
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            GeometryReader { geometry in
                Capsule().fill(.primary.opacity(0.10))
                    .overlay(alignment: .leading) {
                        Capsule().fill(barColor)
                            .frame(width: max(4, geometry.size.width * min(1, consumer.energyScore / peak)))
                    }
            }
            .frame(width: 30, height: 4)
            .accessibilityHidden(true)
            if canQuitApplication(consumer.bundleIdentifier) {
                Button(quitting ? strings.t("Quitting…", "正在退出…") : strings.t("Quit", "退出")) {
                    if let runningApp, !runningApp.isTerminated, runningApp.terminate() { onQuit() }
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(hovered ? Color.red : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(hovered ? 0.08 : 0.04), in: Capsule())
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(quitting || runningApp == nil)
                .help(quitHelp)
                .accessibilityLabel(quitting ? strings.t("Quitting…", "正在退出…") : quitHelp)
            }
        }
        .frame(minHeight: 22)
        .onHover { hovered = $0 }
    }
}
