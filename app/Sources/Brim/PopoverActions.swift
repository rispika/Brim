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
    var actionMessage: String? { usesDirectFeedback ? directMessage : store.actionMessage }

    init(store: BrimStore) {
        self.store = store
        client = DaemonClient(socketPath: store.socketPath)
    }

    var isBusy: Bool { isPerforming || store.isPerformingAction || store.isToppingUp }
    var hasCalibration: Bool { store.snapshot?.activeCalibration != nil }
    private var state: TelemetryState? { store.snapshot?.state }
    var isToppingUpToFull: Bool {
        state?.config?.chargeOnceTarget == 100 || state?.statusMode == .topUp
    }
    var hasChargeOnce: Bool { isToppingUpToFull || (state?.config?.chargeOnceTarget ?? 0) > 0 }

    var canToggleTopUp: Bool {
        guard store.connection == .connected, !isBusy, !hasCalibration else { return false }
        return isToppingUpToFull || (store.canQuickTopUp && state?.chargeControlPaused == false)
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

    func clearFeedback() {
        usesDirectFeedback = false
        directError = nil
        directMessage = nil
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
