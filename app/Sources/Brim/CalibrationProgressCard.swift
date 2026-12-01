import BrimCore
import SwiftUI

struct CalibrationProgressCard: View {
    let calibration: CalibrationStatus
    let actions: PopoverActions
    let panelState: PanelState
    let updatedAt: String?
    let strings: BrimL10n
    @Binding var isExpanded: Bool
    @State private var receivedAt = Date()

    private enum Step: String, CaseIterable {
        case discharge = "DischargeToThreshold"
        case charge = "ChargeToFull"
        case hold = "HoldAfterFull"
        case postHold = "DischargeAfterHold"
        case restore = "RestoreAndFinish"

        func title(_ strings: BrimL10n) -> String {
            switch self {
            case .discharge: strings.actions.discharge
            case .charge: strings.t("Charge", "充电")
            case .hold: strings.t("Hold", "保持")
            case .postHold: strings.t("Post-Hold", "再次放电")
            case .restore: strings.t("Restore", "恢复")
            }
        }
    }

    private var currentStep: Step? { Step(rawValue: calibration.phase) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            PopoverDisclosureButton(title: strings.t("Calibration", "校准"), symbol: "gauge.with.dots.needle.67percent",
                                    isExpanded: isExpanded, strings: strings) {
                if calibration.paused {
                    Text(strings.t("Paused", "已暂停")).font(.caption).foregroundStyle(.secondary)
                }
                if currentStep == .hold { holdCountdown }
            } action: {
                isExpanded.toggle()
            }
            if isExpanded {
                progressTrack
                Text(calibration.message.isEmpty ? currentStep?.title(strings) ?? calibration.phase : calibration.message)
                    .font(.caption)
                    .foregroundStyle(calibration.phase == "Error" ? Color.red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                controls
            }
        }
        .popoverSurface(verticalPadding: 9)
        .onChange(of: updatedAt, initial: true) { receivedAt = .now }
        .onChange(of: calibration.remainingHoldSeconds) { receivedAt = .now }
    }

    @ViewBuilder
    private var holdCountdown: some View {
        if panelState.isOpen && !calibration.paused && calibration.remainingHoldSeconds > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let elapsed = Int(max(0, timeline.date.timeIntervalSince(receivedAt)))
                countdown(max(0, calibration.remainingHoldSeconds - elapsed))
            }
        } else {
            countdown(max(0, calibration.remainingHoldSeconds))
        }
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
            .disabled(!calibration.canPause)
            Button(strings.actions.cancel) {
                actions.clearFeedback()
                Task { await actions.store.cancelCalibration() }
            }
            .disabled(!calibration.canCancel)
        }
        .controlSize(.small)
        .disabled(actions.isBusy)
    }

    private var progressTrack: some View {
        let steps = Step.allCases
        let currentIndex = currentStep.flatMap { steps.firstIndex(of: $0) }
        return HStack(spacing: 4) {
            ForEach(steps, id: \.self) { step in
                let index = steps.firstIndex(of: step) ?? 0
                let isCurrent = currentIndex == index
                let isComplete = currentIndex.map { index < $0 } ?? false
                VStack(spacing: 4) {
                    Capsule().fill(isCurrent ? .indigo : isComplete ? .indigo.opacity(0.40) : .primary.opacity(0.10))
                        .frame(height: 3)
                    Text(step.title(strings))
                        .font(.system(size: 9, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            }
        }
        .accessibilityRepresentation {
            if let currentStep {
                let step = (currentIndex ?? 0) + 1
                Text(strings.t("Step \(step) of \(steps.count), \(currentStep.title(strings))",
                               "第 \(step) 步，共 \(steps.count) 步，\(currentStep.title(strings))"))
            }
        }
    }

    private func countdown(_ seconds: Int) -> some View {
        Text(Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))))
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .accessibilityLabel(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds])))
            .help(strings.t("Hold time remaining", "剩余保持时间"))
    }
}
