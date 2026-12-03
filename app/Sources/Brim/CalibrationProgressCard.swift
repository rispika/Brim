import BrimCore
import SwiftUI

struct CalibrationProgressCard: View {
    let calibration: CalibrationStatus
    let state: TelemetryState?
    let power: PowerTelemetry?
    let actions: PopoverActions
    let panelState: PanelState
    let strings: BrimL10n
    @Binding var isExpanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredStep: CalibrationStep?

    private var targets: CalibrationTargets { CalibrationTargets(status: calibration, state: state) }
    private var presentation: CalibrationPresentation {
        CalibrationPresentation(status: calibration, targets: targets, strings: strings)
    }

    var body: some View {
        CalibrationHoldClock(status: calibration, updatedAt: state?.updatedAt, isVisible: panelState.isOpen) { remaining in
            cardContent(remaining: remaining, hoveredStep: hoveredStep)
        }
        .onChange(of: isExpanded) {
            if !isExpanded { hoveredStep = nil }
        }
        .onChange(of: panelState.isOpen) {
            if !panelState.isOpen { hoveredStep = nil }
        }
    }

    func cardContent(remaining: Int, hoveredStep: CalibrationStep?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            PopoverDisclosureButton(title: strings.t("Calibration", "校准"), symbol: "gauge.with.dots.needle.67percent",
                                    isExpanded: isExpanded, strings: strings) {
                headerProgress(remaining)
            } action: {
                isExpanded.toggle()
            }
            if isExpanded {
                progressTrack(hoveredStep: hoveredStep)
                detailPanel(remaining, hoveredStep: hoveredStep)
                controls
            }
        }
        .popoverSurface(verticalPadding: 9)
    }

    @ViewBuilder
    private func headerProgress(_ remaining: Int) -> some View {
        if presentation.paused {
            SettingsBadge(title: strings.t("Paused", "已暂停"), tint: .orange)
        } else {
            Text(presentation.failed ? strings.t("Stopped", "已停止") : presentation.progress(remaining))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(presentation.failed ? Color.red : .secondary)
        }
    }

    private func progressTrack(hoveredStep: CalibrationStep?) -> some View {
        HStack(spacing: 3) {
            ForEach(CalibrationStep.allCases, id: \.self) { step in
                let status = presentation.stepStatus(step)
                let hovered = hoveredStep == step
                VStack(spacing: 3) {
                    Capsule()
                        .fill(trackTint(status))
                        .frame(height: 3)
                    Text(step.title(strings))
                        .font(.system(size: 9, weight: step == presentation.step ? .semibold : .regular))
                        .foregroundStyle(step == presentation.step ? .primary : .secondary)
                    Text(step.targetLabel(targets, strings))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(.primary.opacity(hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.primary.opacity(hovered ? 0.14 : 0), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { self.hoveredStep = step }
                }
                .help(step.help(targets, strings))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(step.heading(targets, strings))
                .accessibilityValue(status.title(strings) ?? "")
                .accessibilityHint(step.help(targets, strings))
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in
            // Keep the current tip while crossing the gap between steps.
            if !inside { self.hoveredStep = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t("Calibration Steps", "校准步骤"))
    }

    private func trackTint(_ status: CalibrationPresentation.StepStatus) -> Color {
        switch status {
        case .active, .paused: status.tint
        case .complete: .blue.opacity(0.42)
        case .pending, .unknown: .primary.opacity(0.12)
        }
    }

    private func detailPanel(_ remaining: Int, hoveredStep: CalibrationStep?) -> some View {
        // Measure every state at the same width. The overlay keeps hover out of layout.
        ZStack(alignment: .topLeading) {
            liveDetailContent(remaining)
            ForEach(CalibrationStep.allCases, id: \.self) { step in
                stepTipContent(step)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .topLeading) {
            if let step = hoveredStep {
                stepTipContent(step)
            } else {
                liveDetailContent(remaining)
            }
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 7)
                .fill(.primary.opacity(hoveredStep == nil ? 0.035 : 0.065))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredStep)
        }
    }

    private func liveDetailContent(_ remaining: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(presentation.headline(remaining))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(presentation.failed ? Color.red : .primary)
            if presentation.failed, !calibration.message.isEmpty {
                Text(calibration.message)
                    .foregroundStyle(.red)
            }
            if !presentation.detail.isEmpty {
                Text(presentation.detail)
                    .foregroundStyle(.secondary)
            }
            if let warning = presentation.adapterWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if let dischargeWatts {
                Text(dischargeWatts)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(strings.t("Battery power: \(dischargeWatts)", "电池功率：\(dischargeWatts)"))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stepTipContent(_ step: CalibrationStep) -> some View {
        let status = presentation.stepStatus(step)
        let position = step.position
        let count = CalibrationStep.allCases.count
        let heading = step.heading(targets, strings)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(strings.t("Step \(position)/\(count) · \(heading)", "第 \(position)/\(count) 步 · \(heading)"))
                    .font(.caption.weight(.semibold))
                if let title = status.title(strings) {
                    Spacer(minLength: 0)
                    SettingsBadge(title: title, tint: status.tint)
                        .fixedSize()
                }
            }
            Text(step.explanation(targets, strings))
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var dischargeWatts: String? {
        guard presentation.step == .discharge || presentation.step == .postHold,
              !presentation.paused, let watts = power?.calculations.batteryPower, watts.isFinite, watts <= -0.5 else {
            return nil
        }
        return watts.formatted(.number.precision(.fractionLength(1)).locale(strings.settingsLocale)) + " W"
    }

    private var controls: some View {
        HStack(spacing: 7) {
            Button(calibration.paused ? strings.t("Resume", "继续") : strings.t("Pause", "暂停")) {
                actions.clearFeedback()
                Task {
                    if calibration.paused {
                        await actions.store.resumeCalibration()
                    } else {
                        await actions.store.pauseCalibration()
                    }
                }
            }
            .disabled(!calibration.canPause || actions.isBusy)
            Button(strings.actions.cancel) {
                actions.clearFeedback()
                Task { await actions.store.cancelCalibration() }
            }
            .disabled(!calibration.canCancel || actions.isBusy)
            Spacer(minLength: 0)
            Text(targets.summary(strings))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help(targets.sequence(strings))
        }
        .controlSize(.small)
    }
}
