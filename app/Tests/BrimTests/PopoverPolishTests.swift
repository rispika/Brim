import AppKit
import BrimCore
import SwiftUI
import Testing
@testable import Brim

@MainActor
struct PopoverPolishTests {
    private let contentWidth = BrimGlass.panelWidth - 2 * BrimGlass.popoverHorizontalPadding

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func healthUsesComplementaryCapacityAndWear(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let measured = PopoverBatteryHealth(power: try power(), strings: strings)
        #expect(measured.capacityText == "97.5%")
        #expect(measured.summary == strings.t("97.5% · Wear 2.5%", "97.5% · 损耗 2.5%"))
        #expect(measured.explanation.contains(strings.t("macOS System Settings reports 100%", "macOS 系统设置显示为 100%")))

        let roundingBoundary = PopoverBatteryHealth(power: try power(maximum: 9755, design: 10000), strings: strings)
        #expect(roundingBoundary.summary == strings.t("97.6% · Wear 2.4%", "97.6% · 损耗 2.4%"))

        let missingDesign = PopoverBatteryHealth(power: try power(design: 0), strings: strings)
        #expect(missingDesign.summary == "97%")
        let aboveDesign = PopoverBatteryHealth(power: try power(maximum: 8600), strings: strings)
        #expect(aboveDesign.summary == "100.2%")
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func sliderRendersItsTickBoundsInOneRow(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let trackWidth = contentWidth - 24 // The hero card insets the track on both sides.
        let scales: [(ClosedRange<Double>, [Int])] = [
            (10...100, [10, 50, 80, 100]),
            (20...100, [20, 60, 80, 100]),
            (80...100, [80, 100]),
            (85...95, [85, 95]),
            (80...80, [80]),
        ]
        for (bounds, ticks) in scales {
            let row = ChargeLimitTickRow(range: bounds, strings: strings, canAdjust: true) { _ in }
            #expect(row.ticks == ticks)
            for scheme in [ColorScheme.light, .dark] {
                let renderer = ImageRenderer(content: row.environment(\.colorScheme, scheme))
                renderer.proposedSize = ProposedViewSize(width: trackWidth, height: nil)
                let image = try #require(renderer.cgImage)
                #expect(image.width == Int(trackWidth))
                #expect(image.height == 16)

                // Check the pixels near each expected anchor so an empty or clipped label fails.
                let bitmap = NSBitmapImageRep(cgImage: image)
                for tick in ticks {
                    let fraction = (Double(tick) - bounds.lowerBound) / max(1, bounds.upperBound - bounds.lowerBound)
                    let x = Int(fraction * trackWidth)
                    let columns = max(0, x - 20)..<min(image.width, x + 20)
                    let hasLabel = columns.contains { column in
                        (0..<image.height).contains { y in
                            (bitmap.colorAt(x: column, y: y)?.alphaComponent ?? 0) > 0.25
                        }
                    }
                    #expect(hasLabel, "\(tick)% missing in \(language) using the \(bounds) scale")
                }
            }
        }

        let slider = ChargeLimitSliderView(actions: PopoverActions(store: BrimStore()),
                                           state: try state(delta: 5), battery: nil, strings: strings)
        let size = fittingSize(slider, width: trackWidth)
        #expect(abs(size.width - trackWidth) < 0.5)
        #expect(size.height <= 78)
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func powerFlowAndQuickActionsFitThePanel(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let actions = PopoverActions(store: BrimStore())
        let power = try power()
        let scenarios = [try state(), try state(adapterControl: false, delta: 5), try state(pluggedIn: false)]
        for state in scenarios {
            let flow = PowerFlowView(power: power, state: state, panelState: PanelState(), strings: strings)
            let quickActions = QuickActionsBar(actions: actions, state: state, strings: strings,
                                               focusCalibration: {}, onShowEnergyUsers: {})
            for scheme in [ColorScheme.light, .dark] {
                let flowSize = fittingSize(flow.environment(\.colorScheme, scheme))
                let actionsSize = fittingSize(quickActions.environment(\.colorScheme, scheme))
                #expect(abs(flowSize.width - contentWidth) < 0.5)
                #expect(flowSize.height == 132)
                #expect(abs(actionsSize.width - contentWidth) < 0.5)
                #expect(actionsSize.height == 32)
            }
        }

        let allProtections = ProtectionStatusStrip(actions: actions, state: try state(delta: 5, paused: true),
                                                   strings: strings, onOpenSettings: { _ in })
        let protectionSize = fittingSize(allProtections)
        #expect(abs(protectionSize.width - contentWidth) < 0.5)
        #expect(protectionSize.height == 24)
    }

    @Test
    func sailingToggleRespectsCurrentDeltaAndBackend() throws {
        let actions = PopoverActions(store: BrimStore())
        func target(for state: TelemetryState) -> Int? {
            QuickActionsBar(actions: actions, state: state, strings: BrimL10n(language: .english),
                            focusCalibration: {}, onShowEnergyUsers: {}).sailingToggleDelta
        }
        #expect(target(for: try state()) == 5)
        #expect(target(for: try state(delta: 5)) == 0)
        #expect(target(for: try state(upperLimit: 12)) == 2)
        #expect(target(for: try state(upperLimit: 10)) == nil)
        #expect(target(for: try state(mode: .native)) == nil)
        #expect(target(for: try state(chargingControl: false)) == nil)
    }

    private func fittingSize(_ view: some View, width: CGFloat? = nil) -> CGSize {
        NSHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: width ?? contentWidth, height: .greatestFiniteMagnitude))
    }

    private func power(maximum: Int = 8364, design: Int = 8579) throws -> PowerTelemetry {
        try JSONDecoder().decode(PowerTelemetry.self, from: Data("""
        {
            "Adapter": {"InputVoltage": 20.1, "InputAmperage": 3.3, "RatedWatts": 67},
            "Battery": {"MaxCapacity": \(maximum), "DesignCapacity": \(design), "CycleCount": 35,
                        "CellImbalanceMV": 1},
            "Calculations": {"ACPower": 40, "BatteryPower": 0, "SystemPower": 40,
                             "HealthByMaxCapacity": 97, "HealthByNominalCapacity": 100, "WearPercent": 2.5}
        }
        """.utf8))
    }

    private func state(pluggedIn: Bool = true, mode: ChargeControlMode = .legacy,
                       chargingControl: Bool = true, adapterControl: Bool = true,
                       upperLimit: Int = 80, delta: Int = 0, paused: Bool = false) throws -> TelemetryState {
        try JSONDecoder().decode(TelemetryState.self, from: Data("""
        {
            "pluggedIn": \(pluggedIn), "adapterEnabled": true, "currentCharge": 78,
            "chargeControlMode": "\(mode.rawValue)", "upperLimit": \(upperLimit), "lowerLimit": \(upperLimit - delta),
            "capabilities": {"chargingControl": \(chargingControl), "chargeControlMode": "\(mode.rawValue)",
                             "adapterControl": \(adapterControl), "sleepHooks": true, "magSafeLED": true, "calibration": true},
            "config": {"lowerLimitDelta": \(delta), "heatProtectionEnabled": true, "autoDischarge": true,
                       "disableChargingPreSleep": true, "disableUntil": \(paused ? "\"2000-01-01T00:00:00Z\"" : "null")},
            "lowPowerMode": {"supported": true, "active": false, "batteryActive": false, "acActive": false},
            "version": "test", "updatedAt": "2026-12-08T23:00:00Z"
        }
        """.utf8))
    }
}
