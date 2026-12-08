import BrimCore
import Observation

@MainActor
@Observable
final class PopoverActions {
    private let client: DaemonClient
    let store: BrimStore
    private(set) var isPerforming = false
    private enum Success {
        case chargeCanceled, discharging, adapterRestored
        case chargingTo(Int), limitPaused(hours: Int)

        func message(_ strings: BrimL10n) -> String {
            switch self {
            case .chargeCanceled: strings.t("One-time charge canceled", "已取消单次充电")
            case .discharging: strings.t("Discharging on battery", "正在使用电池放电")
            case .adapterRestored: strings.t("Adapter power restored", "已恢复电源适配器供电")
            case .chargingTo(let target):
                strings.t("Charging to \(target)% once", "正在单次充电至 \(target)%")
            case .limitPaused(let hours):
                strings.t("Charge limit paused for \(hours)h", "充电上限已暂停 \(hours) 小时")
            }
        }
    }

    private var directError: (any Error)?
    private var directSuccess: Success?
    private var usesDirectFeedback = false

    var actionFailure: (any Error)? { usesDirectFeedback ? directError : store.actionFailure }

    func actionMessage(_ strings: BrimL10n) -> String? {
        if usesDirectFeedback { return directSuccess?.message(strings) }
        guard let message = store.actionMessage, !message.isEmpty, message != "ok" else { return nil }
        return strings.t("Action completed", "操作已完成")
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
            perform(success: .chargeCanceled) { try await $0.cancelChargeOnce() }
        } else {
            clearFeedback()
            store.quickTopUp()
        }
    }

    func toggleDischarge() {
        guard canToggleDischarge, let enabled = state?.adapterEnabled else { return }
        perform(success: enabled ? .discharging : .adapterRestored) {
            try await $0.setAdapter(enabled: !enabled)
        }
    }

    func cancelOneTimeCharge() {
        guard store.connection == .connected, !isBusy, !hasCalibration, hasChargeOnce else { return }
        perform(success: .chargeCanceled) {
            try await $0.cancelChargeOnce()
        }
    }

    func chargeOnce(to target: Int) {
        guard canStartTopUp else { return }
        clearFeedback()
        Task {
            if await store.chargeOnce(target: target) != nil {
                showSuccess(.chargingTo(target))
            }
        }
    }

    func pauseChargeLimit(hours: Int) {
        clearFeedback()
        Task {
            if await store.disable(for: "\(hours)h") != nil {
                showSuccess(.limitPaused(hours: hours))
            }
        }
    }

    func clearFeedback() {
        usesDirectFeedback = false
        directError = nil
        directSuccess = nil
    }

    private func showSuccess(_ success: Success) {
        usesDirectFeedback = true
        directSuccess = success
    }

    private func perform(
        success: Success, _ command: @escaping @Sendable (DaemonClient) async throws -> String
    ) {
        clearFeedback()
        usesDirectFeedback = true
        isPerforming = true
        Task {
            defer { isPerforming = false }
            do {
                _ = try await command(client)
                directSuccess = success
            } catch {
                directError = error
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
