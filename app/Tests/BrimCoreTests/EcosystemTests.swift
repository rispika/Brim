import Foundation
import Testing
@testable import BrimCore

struct EcosystemTests {
    @Test func widgetFreshnessAndReloads() {
        let now = Date()
        let first = WidgetSnapshot(date: now, charge: 74, limit: 80, plugged: true)
        #expect(!first.isStale(at: now.addingTimeInterval(1800)))
        #expect(first.isStale(at: now.addingTimeInterval(1801)))
        #expect(!WidgetSnapshot(date: now.addingTimeInterval(59), charge: 75, limit: 80, plugged: true).shouldReload(after: first))
        #expect(WidgetSnapshot(date: now.addingTimeInterval(60), charge: 75, limit: 80, plugged: true).shouldReload(after: first))
        #expect(!WidgetSnapshot(date: now.addingTimeInterval(61), charge: 74, limit: 80, plugged: true).shouldReload(after: first))
    }

    @Test func singleActivePDProfile() {
        for explicit in [false, true] {
            let profiles = [PDProfile(voltageV: 5, maxCurrentA: 3, watts: 15, active: nil),
                            PDProfile(voltageV: 20, maxCurrentA: 3, watts: 60, active: explicit)]
            let report = CommunityReport(modelIdentifier: "", model: "", macOS: "", kernel: "", backend: "",
                capabilities: [:], supportedLimits: nil, ratedWatts: nil, inputVoltage: nil, inputAmperage: nil,
                profiles: profiles, activePDIndex: 1)
            #expect(report.markdown.components(separatedBy: "(active)").count == 2)
            #expect(report.markdown.contains(explicit ? "60 W (active)" : "15 W (active)"))
        }
    }

    @Test func allDayTravelUsesLocalMorning() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let event = Departure(identifier: "trip", title: "出差", start: midnight, isAllDay: true, calendar: calendar)
        let due = event.readyBy(now: midnight.addingTimeInterval(-3600))
        #expect(calendar.component(.hour, from: event.start) == 8)
        #expect(calendar.component(.minute, from: event.start) == 30)
        #expect(calendar.component(.hour, from: due) == 8)
        #expect(calendar.isDate(due, inSameDayAs: midnight))
    }

    @Test func travelWindowAndOccurrences() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let flight = Departure(identifier: "series", title: "FLIGHT 001", start: now.addingTimeInterval(7200))
        let train = Departure(identifier: "series", title: "高铁到站", start: now.addingTimeInterval(900))
        let past = Departure(identifier: "old", title: "Travel", start: now.addingTimeInterval(-60))
        func suggest(_ words: String = Departure.keywords, ignored: Set<String> = [], limit: Int = 80,
                     plan: Bool = false, hours: Int = 24) -> Departure? {
            Departure.suggestion([flight, train, past], keywords: words, now: now, hours: hours,
                                 ignored: ignored, limit: limit, hasPlan: plan)
        }
        #expect(suggest() == train)
        #expect(suggest(ignored: [train.id]) == flight)
        #expect(suggest(ignored: [train.id, flight.id]) == nil)
        #expect(suggest(" ,， ") == nil)
        #expect(suggest("meet， flight ") == flight)
        #expect(suggest("flight", hours: 1) == nil)
        #expect(suggest(limit: 100) == nil)
        #expect(suggest(plan: true) == nil)
        #expect(train.readyBy(now: now) == train.start)
        #expect(flight.readyBy(now: now) == now.addingTimeInterval(5400))
    }

    @Test func bluetoothReadings() throws {
        let keyboard = try #require(PeripheralBattery.parse(["Product": "Magic Keyboard", "BatteryPercent": 20]).first)
        #expect(!keyboard.isLow(threshold: 20))
        #expect(keyboard.isLow(threshold: 21))
        for value in [-1, 101, 255] {
            #expect(PeripheralBattery.parse(["Name": "Mouse", "BatteryPercent": value]).isEmpty)
        }
        #expect(PeripheralBattery.parse(["Name": "Mouse", "Connected": false, "BatteryPercent": 10]).isEmpty)
        #expect(PeripheralBattery.parse(["Name": "Mouse", "Transport": "USB", "BatteryPercent": 10]).isEmpty)
        let data = Data("""
        {"SPBluetoothDataType":[{"device_connected":[{"AirPods":{"device_batteryLevelLeft":"15%",
        "device_batteryLevelRight":"50%","device_batteryLevelCase":"0%"}}],
        "device_not_connected":[{"Other":{"device_batteryLevelMain":"35%"}}]}]}
        """.utf8)
        let pods = PeripheralBattery.connectedDevices(data)
        #expect(pods.map(\.part) == [.left, .right, .chargingCase])
        #expect(pods.map(\.percent) == [15, 50, 0])
    }

    @Test func settingsPreviewKeepsUserPreferencesSeparate() async throws {
        let path = temporarySocketPath()
        let server = try MockUnixServer(path: path) { connection in
            let request = try connection.readRequest()
            switch request.startLine {
            case "GET /config/bundle HTTP/1.1":
                try connection.writeResponse(#"{"version":1,"upperLimit":80}"#)
            case "PUT /config/bundle?dryRun=true HTTP/1.1":
                #expect(String(decoding: request.body, as: UTF8.self).contains("onTopUpComplete"))
                try connection.writeResponse(#"{"temporaryActionConflict":true,"changed":["upperLimit"],"notifications":{"enabled":false}}"#)
            default: Issue.record("Unexpected request")
            }
        }
        defer { server.stop() }
        let client = DaemonClient(socketPath: path)
        let data = try await client.exportSettings(notifications: .init())
        let preview = try await client.importSettings(data, dryRun: true, current: .init())
        #expect(preview.changed == ["upperLimit", "notifications"])
        #expect(!preview.notifications.enabled)
        #expect(preview.temporaryActionConflict == true)
    }

    @Test func reportUsesOnlyPublicFields() throws {
        let json = telemetryJSON(charge: 65)
            .replacingOccurrences(of: #""CycleCount": 180"#, with: #""CycleCount": 180, "Serial":"PRIVATE-SERIAL""#)
            .replacingOccurrences(of: #""InputVoltage": 20.5"#, with: #""InputVoltage": 20.5, "Name":"/Users/secret-name", "PDProfiles":[{"VoltageV":20,"MaxCurrentA":3,"Watts":60,"Active":true}]"#)
            .replacingOccurrences(of: #""chargingControl": true"#, with: #""chargingControl": true, "smcKeys":{"CHTE":true,"private-SSID":true}"#)
            .replacingOccurrences(of: #""message": """#, with: #""message": "private-SSID""#)
        let snapshot = try JSONDecoder().decode(TelemetrySnapshot.self, from: Data(json.utf8))
        #expect(snapshot.power?.battery.serial == "PRIVATE-SERIAL")
        let report = DiagnosticsExporter.community(snapshot: snapshot)
        let combined = report.markdown + String(decoding: try report.json(), as: UTF8.self)
        for value in ["PRIVATE-SERIAL", "private-SSID", "secret-name", "/Users/"] {
            #expect(!combined.contains(value))
        }
        #expect(report.markdown.contains("PowerUIAgent"))
        #expect(report.markdown.contains("CHTE"))
        #expect(report.markdown.contains("60 W (active)"))
        #expect(!report.kernel.isEmpty)
    }
}
