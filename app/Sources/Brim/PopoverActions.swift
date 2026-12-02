import BrimCore
import Observation

@MainActor
@Observable
final class PopoverActions {
    private let client: DaemonClient
    let store: BrimStore
    private(set) var isPerforming = false
    private var directError: String?
    private var directMessage: String?
    private var usesDirectFeedback = false

    var actionError: String? { usesDirectFeedback ? directError : store.actionError }
    var actionMessage: String? {
        if usesDirectFeedback { return directMessage }
        return store.actionMessage == "ok" ? nil : store.actionMessage
    }

    init(store: BrimStore) {
        self.store = store
        client = DaemonClient(socketPath: store.socketPath)
    }

    var isBusy: Bool { isPerforming || store.isPerformingAction || store.isToppingUp }
    var hasCalibration: Bool { store.snapshot?.activeCalibration != nil }
    private var state: TelemetryState? { store.snapshot?.state }
    var isToppingUpToFull: Bool {
        if let target = state?.config?.chargeOnceTarget, target > 0 { return target == 100 }
        return state?.statusMode == .topUp
    }
    var hasChargeOnce: Bool { isToppingUpToFull || (state?.config?.chargeOnceTarget ?? 0) > 0 }

    var canToggleTopUp: Bool {
        guard store.connection == .connected, !isBusy, !hasCalibration else { return false }
        return isToppingUpToFull || canStartTopUp
    }

    var canStartTopUp: Bool {
        guard let state else { return false }
        return store.canQuickTopUp && !isBusy && !hasCalibration && !hasChargeOnce
            && !state.chargeControlPaused && state.upperLimit < 100
            && (state.currentCharge ?? store.snapshot?.power?.battery.systemChargePercent ?? 0) < 100
            && state.config?.adapterDisableUntil == nil
            && (state.adapterEnabled != false || state.autoDischargeActive == true)
    }

    var canToggleDischarge: Bool {
        store.connection == .connected && !isBusy && !hasCalibration
            && state?.capabilities.adapterControl == true && state?.adapterEnabled != nil
            && (state?.adapterEnabled == false || !hasChargeOnce)
    }

    func toggleTopUp() {
        guard canToggleTopUp else { return }
        if isToppingUpToFull {
            perform(successMessage: "Top Up canceled") { try await $0.cancelChargeOnce() }
        } else {
            clearFeedback()
            store.quickTopUp()
        }
    }

    func toggleDischarge() {
        guard canToggleDischarge, let enabled = state?.adapterEnabled else { return }
        perform(successMessage: enabled ? "Discharging on battery" : "Adapter power restored") {
            try await $0.setAdapter(enabled: !enabled)
        }
    }

    func cancelOneTimeCharge(strings: BrimL10n) {
        guard store.connection == .connected, !isBusy, !hasCalibration, hasChargeOnce else { return }
        perform(successMessage: strings.t("One-time charge canceled", "已取消单次充电")) {
            try await $0.cancelChargeOnce()
        }
    }

    func chargeOnce(to target: Int, strings: BrimL10n) {
        guard canStartTopUp else { return }
        clearFeedback()
        Task {
            if await store.chargeOnce(target: target) != nil {
                showMessage(strings.t("Charging to \(target)% once", "正在单次充电至 \(target)%"))
            }
        }
    }

    func pauseChargeLimit(hours: Int, strings: BrimL10n) {
        clearFeedback()
        Task {
            if await store.disable(for: "\(hours)h") != nil {
                showMessage(strings.t("Charge limit paused for \(hours)h", "充电上限已暂停 \(hours) 小时"))
            }
        }
    }

    func clearFeedback() {
        usesDirectFeedback = false
        directError = nil
        directMessage = nil
    }

    private func showMessage(_ message: String) {
        usesDirectFeedback = true
        directMessage = message
    }

    private func perform(
        successMessage: String, _ command: @escaping @Sendable (DaemonClient) async throws -> String
    ) {
        clearFeedback()
        usesDirectFeedback = true
        isPerforming = true
        Task {
            defer { isPerforming = false }
            do {
                _ = try await command(client)
                directMessage = successMessage
            } catch {
                directError = error.localizedDescription
            }
        }
    }
}

extension TelemetrySnapshot {
    var activeCalibration: CalibrationStatus? {
        guard let calibration, calibration.phase != "Idle" else { return nil }
        return calibration
    }
}
