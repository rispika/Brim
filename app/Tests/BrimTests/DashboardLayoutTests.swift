import BrimCore
import SwiftUI
import Testing
@testable import Brim

@MainActor
struct DashboardLayoutTests {
    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func toolbarKeepsPickerCenteredAndClearAtMinimumWidth(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let toolbar = DashboardToolbar(
            snapshot: try snapshot(), strings: strings, selectedRange: .constant(.live),
            onGenerateShareCard: {}
        )
        let width: CGFloat = 760
        #expect(abs(fittingHeight(toolbar, width: width) - 52) < 0.5)

        var titleFrame: CGRect?
        var pickerFrame: CGRect?
        var reportFrame: CGRect?
        let host = NSHostingView(rootView: DashboardToolbarLayout {
            toolbar.title.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { titleFrame = $0 }
            toolbar.rangePicker.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pickerFrame = $0 }
            toolbar.reportButton.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { reportFrame = $0 }
        })
        host.frame = CGRect(x: 0, y: 0, width: width, height: 52)
        host.layoutSubtreeIfNeeded()

        let title = try #require(titleFrame)
        let picker = try #require(pickerFrame)
        let report = try #require(reportFrame)
        #expect(title.minX >= BrimGlass.trafficLightInset - 0.5)
        #expect(abs(picker.midX - width / 2) < 0.5)
        #expect(title.maxX + 10 <= picker.minX)
        #expect(picker.maxX + 10 <= report.minX)
        #expect(report.maxX <= width - 15.5)
        let reportIdealWidth = NSHostingController(rootView: toolbar.reportButton.fixedSize())
            .sizeThatFits(in: CGSize(width: width, height: 52)).width
        #expect(abs(report.width - reportIdealWidth) < 0.5)
        for frame in [title, picker, report] {
            #expect(frame.minY >= 0 && frame.maxY <= 52)
        }
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func heroFitsOnAdapterAndBattery(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)

        for (pluggedIn, adapterEnabled) in [(true, true), (false, false), (true, false)] {
            let snapshot = try snapshot(pluggedIn: pluggedIn, adapterEnabled: adapterEnabled)
            let hero = DashboardHealthHero(
                snapshot: snapshot,
                strings: strings,
                temperatureUnit: .celsius,
                onGenerateShareCard: {}
            )
            for width in [520.0, 720.0] {
                for scheme in [ColorScheme.light, .dark] {
                    let height = fittingHeight(
                        hero.environment(\.colorScheme, scheme),
                        width: width
                    )
                    #expect(height <= 240, "height \(height) at width \(width), plugged in: \(pluggedIn), adapter enabled: \(adapterEnabled)")
                }
            }
        }
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func liveCardsFitSingleAndPairedColumns(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let snapshot = try snapshot()
        let events = (0..<12).map {
            ActivityEvent(id: "\($0)", ts: 1_796_854_000 - Int64($0) * 60, category: "limit",
                          title: "Charge limit temporarily disabled", detail: "80% to 100%")
        }

        for (width, compact) in [(520.0, false), ((720.0 - 14) / 2, true)] {
            let cells = CellBalanceQuadrant(battery: snapshot.power?.battery, strings: strings)
            let pd = PDProfileQuadrant(power: snapshot.power, strings: strings, fillsRow: compact)
            let emptyActivity = DashboardActivityCard(events: [], isConnected: true, isLoading: false,
                                                      strings: strings, compact: compact)
            let activity = DashboardActivityCard(events: events, isConnected: true, isLoading: false,
                                                 strings: strings, compact: compact)
            let hardware = DashboardHardwareCard(snapshot: snapshot, lowPowerStatus: nil, strings: strings,
                                                 showsLiveQuadrantSections: false)
            let historicalHardware = DashboardHardwareCard(snapshot: snapshot, lowPowerStatus: nil, strings: strings)

            #expect(fittingHeight(cells, width: width) <= 210)
            #expect(fittingHeight(pd, width: width) <= 180)
            #expect(fittingHeight(emptyActivity, width: width) <= 110)
            #expect(fittingHeight(hardware, width: width) < fittingHeight(historicalHardware, width: width))

            if compact {
                let threeEvents = DashboardActivityCard(events: Array(events.prefix(3)), isConnected: true,
                                                       isLoading: false, strings: strings, compact: true)
                let height = fittingHeight(activity, width: width)
                #expect(abs(height - fittingHeight(threeEvents, width: width)) < 0.5)
                #expect(height <= 195)

                let paired = HStack(alignment: .top, spacing: 14) {
                    pd.frame(minWidth: 0, maxWidth: .infinity)
                    activity.frame(minWidth: 0, maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
                #expect(abs(fittingHeight(paired, width: 720) - max(height, fittingHeight(pd, width: width))) < 0.5)
            } else {
                #expect(fittingHeight(activity, width: width) > fittingHeight(emptyActivity, width: width))
            }
        }
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func normalizesAdapterNames(language: AppLanguage) {
        let strings = BrimL10n(language: language)
        #expect(dashboardAdapterName("pd charger", strings: strings) == "USB-C PD")
        #expect(dashboardAdapterName("  PD Charger\n", strings: strings) == "USB-C PD")
        #expect(dashboardAdapterName("Apple 67W USB-C Power Adapter", strings: strings) == "Apple 67W USB-C Power Adapter")
        #expect(dashboardAdapterName(" ", strings: strings) == nil)
        #expect(dashboardAdapterName(nil, strings: strings) == nil)
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func cellBalanceMatchesPairedChartRowHeight(language: AppLanguage) throws {
        let strings = BrimL10n(language: language)
        let snapshot = try snapshot()
        let rowWidth: CGFloat = 720
        let chartHeight: CGFloat = 250

        var leftFrame: CGRect?
        var rightFrame: CGRect?
        let row = HStack(alignment: .top, spacing: 14) {
            Color.clear
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(height: chartHeight)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { leftFrame = $0 }
            CellBalanceQuadrant(battery: snapshot.power?.battery, strings: strings, fillsRow: true)
                .frame(minWidth: 0, maxWidth: .infinity)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rightFrame = $0 }
        }
        .fixedSize(horizontal: false, vertical: true)

        let measuredHeight = fittingHeight(row, width: Double(rowWidth))
        #expect(abs(measuredHeight - Double(chartHeight)) < 0.5)

        let host = NSHostingView(rootView: row)
        host.frame = CGRect(x: 0, y: 0, width: rowWidth, height: measuredHeight)
        host.layoutSubtreeIfNeeded()

        let left = try #require(leftFrame)
        let right = try #require(rightFrame)
        #expect(abs(left.minY - right.minY) < 0.5)
        #expect(abs(left.maxY - right.maxY) < 0.5)
        #expect(abs(right.height - chartHeight) < 0.5)
    }

    private func fittingHeight(_ view: some View, width: Double, sourceLocation: SourceLocation = #_sourceLocation) -> Double {
        let size = NSHostingController(rootView: view.fixedSize(horizontal: false, vertical: true))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        #expect(abs(size.width - width) < 0.5, "measured width \(size.width), proposed width \(width)",
                sourceLocation: sourceLocation)
        #expect(size.height.isFinite && size.height > 0, "invalid measured height \(size.height)",
                sourceLocation: sourceLocation)
        return size.height
    }

    private func snapshot(pluggedIn: Bool = true, adapterEnabled: Bool = true) throws -> TelemetrySnapshot {
        let onAdapter = pluggedIn && adapterEnabled
        return try JSONDecoder().decode(TelemetrySnapshot.self, from: Data("""
        {
            "power": {
                "Adapter": {
                    "InputVoltage": 20, "InputAmperage": 0.6, "RatedWatts": 65,
                    "Name": "pd charger", "ExternalConnected": \(pluggedIn),
                    "PDProfiles": [
                        {"VoltageV": 5, "MaxCurrentA": 3, "Watts": 15},
                        {"VoltageV": 9, "MaxCurrentA": 3, "Watts": 27},
                        {"VoltageV": 15, "MaxCurrentA": 3, "Watts": 45},
                        {"VoltageV": 20, "MaxCurrentA": 3.25, "Watts": 65, "Active": true}
                    ]
                },
                "Battery": {
                    "CycleCount": 35, "DesignCycleCount": 1000, "MaxCapacity": 8365, "DesignCapacity": 8579,
                    "CellVoltagesMV": [4099, 4098, 4097], "CellImbalanceMV": 2,
                    "InternalResistanceMOhm": 58, "TimeRemainingMinutes": 143, "TemperatureC": 29
                },
                "Calculations": {
                    "ACPower": \(onAdapter ? 11.9 : 0), "BatteryPower": \(onAdapter ? 0 : -11.9),
                    "SystemPower": 11.9, "HealthByMaxCapacity": 97
                }
            },
            "state": {
                "currentCharge": \(onAdapter ? 79 : 80), "pluggedIn": \(pluggedIn), "adapterEnabled": \(adapterEnabled),
                "upperLimit": 80, "lowerLimit": 75, "chargeControlMode": "legacy",
                "capabilities": {
                    "chargingControl": true, "chargeControlMode": "legacy", "sleepHooks": true,
                    "magSafeLED": true, "adapterControl": true, "calibration": true
                },
                "version": "test", "updatedAt": "2026-12-08T23:00:00Z"
            }
        }
        """.utf8))
    }
}
