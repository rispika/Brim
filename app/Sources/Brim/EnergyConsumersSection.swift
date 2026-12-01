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
                    self.isSampling = false
                }
            }
        } else {
            guard let samplingTask else { return }
            samplingTask.cancel()
            self.samplingTask = nil
            consumers = []
            isSampling = true
            resetTask = Task { [sampler] in
                // A canceled task may still be finishing a sample on the actor.
                await samplingTask.value
                await sampler.reset()
            }
        }
    }

    func remove(_ consumer: EnergyConsumer) {
        consumers.removeAll { $0.id == consumer.id }
    }
}

struct EnergyConsumersSection: View {
    let panelState: PanelState
    let strings: BrimL10n

    private var monitor: EnergyMonitorViewModel { panelState.energyMonitor }
    private var expanded: Bool { panelState.isEnergyExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PopoverDisclosureButton(
                title: strings.t("Significant Energy", "高耗能应用"), symbol: "bolt", isExpanded: expanded, strings: strings
            ) {
                if expanded {
                    Text(monitor.consumers.count, format: .number)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.primary.opacity(0.065), in: Capsule())
                        .accessibilityLabel(strings.t("\(monitor.consumers.count) apps", "\(monitor.consumers.count) 个应用"))
                }
            } action: {
                panelState.isEnergyExpanded.toggle()
            }

            if expanded {
                if monitor.isSampling {
                    emptyState(strings.t("Sampling…", "正在采样…"))
                } else if monitor.consumers.isEmpty {
                    emptyState(strings.t("No apps using significant energy", "没有高耗能应用"))
                } else {
                    let peak = max(monitor.consumers.first?.energyScore ?? 1, 1)
                    ForEach(monitor.consumers) { consumer in
                        EnergyConsumerRow(consumer: consumer, peak: peak, strings: strings) { monitor.remove(consumer) }
                    }
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 22)
            .padding(.bottom, 2)
    }
}

private struct EnergyConsumerRow: View {
    let consumer: EnergyConsumer
    let peak: Double
    let strings: BrimL10n
    let onQuit: () -> Void

    private var application: NSRunningApplication? {
        guard let application = NSRunningApplication(processIdentifier: consumer.pid),
              !application.isTerminated, application.bundleIdentifier == consumer.bundleIdentifier else { return nil }
        return application
    }

    var body: some View {
        let runningApp = application
        let cpuPercent = consumer.cpuPercent.formatted(.number.precision(.fractionLength(1)))
        let quitHelp = strings.t("Quit \(consumer.name)", "退出 \(consumer.name)")
        HStack(spacing: 7) {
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
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .help(consumer.name)
            Spacer(minLength: 3)
            Text("\(cpuPercent)%")
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help(strings.t("CPU use", "CPU 使用率"))
                .accessibilityLabel(strings.t("\(cpuPercent) percent CPU", "CPU 使用率 \(cpuPercent)%"))
            GeometryReader { geometry in
                Capsule().fill(.primary.opacity(0.09))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.accentColor.opacity(0.65))
                            .frame(width: geometry.size.width * min(1, consumer.energyScore / peak))
                    }
            }
            .frame(width: 32, height: 4)
            .accessibilityHidden(true)
            Button(strings.t("Quit", "退出")) {
                if let runningApp, !runningApp.isTerminated, runningApp.terminate() { onQuit() }
            }
            .controlSize(.mini)
            .buttonStyle(.borderless)
            .disabled(runningApp == nil)
            .help(quitHelp)
            .accessibilityLabel(quitHelp)
        }
        .frame(minHeight: 22)
    }
}
