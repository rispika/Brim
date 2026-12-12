import BrimCore
import BrimWidget
import Foundation
import SwiftUI
import Testing
@testable import Brim

struct SmartPowerTests {
    @Test func readyRequestHasUnixDeadline() throws {
        let request = SmartRequest("ready", date: Date(timeIntervalSince1970: 123456), target: 95)
        let data = try JSONEncoder().encode(request)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["deadline"] as? Int == 123456)
        #expect(object["target"] as? Int == 95)
        #expect(object["action"] as? String == "ready")
    }

    @Test func profileAndInsightsWireFormat() throws {
        let data = Data("""
        {"active":"Dock","days":30,"drift":5,"input":20,"load":38,"paused":false,
         "wiFiMissing":true,"remind":false,"deficit":true,"bottleneck":false,
         "plan":{"start":10,"deadline":20,"target":90},"savedSeconds":3600,"heatEvents":2,
         "lastFull":0,"profiles":[{"name":"Dock","enabled":true,"displays":-2,"displayName":"",
         "adapterName":"","ssid":"","minWatts":90,"maxWatts":0,"limit":80,"band":5,
         "sailing":true,"batterySaver":false}]}
        """.utf8)
        let status = try JSONDecoder().decode(SmartStatus.self, from: data)
        #expect(status.settings.profiles.first?.minWatts == 90)
        let json = """
        {"state":{"upperLimit":80,"lowerLimit":75,"chargeControlMode":"legacy","version":"test",
         "updatedAt":"today","capabilities":{"chargingControl":true,"chargeControlMode":"legacy",
         "sleepHooks":true,"magSafeLED":false,"adapterControl":false,"calibration":false},
         "smart":\(String(decoding: data, as: UTF8.self))}}
        """
        let snapshot = try JSONDecoder().decode(TelemetrySnapshot.self, from: Data(json.utf8))
        #expect(snapshot.state?.smart?.active == "Dock")
        let report = DiagnosticsExporter.generate(snapshot: snapshot, appVersion: "test",
            installStatus: .init(helperInstalled: true, plistInstalled: true, socketPresent: true, bundledHelperPath: nil),
            maxLogLines: 0)
        #expect(report.telemetry?.state?.upperLimit == 80)
        #expect(report.telemetry?.state?.smart == nil)
        #expect(status.plan?.startDate == Date(timeIntervalSince1970: 10))
        #expect(status.insights(.init(language: .simplifiedChinese)).contains("高温保护 2 次"))
    }

    @MainActor @Test func widgetReadsOnlyPublicSnapshot() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let value = WidgetSnapshot(date: Date(timeIntervalSince1970: 100), charge: 70, limit: 80, plugged: true)
        try value.write(to: url)
        let result = try WidgetSnapshot.read(from: url)
        #expect(result == value)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(Set(json.keys) == Set(["date", "charge", "limit", "plugged"]))
        for sample in [result, nil] {
            let view = BrimWidgetView(value: sample).frame(width: 160, height: 160)
            #expect(ImageRenderer(content: view).nsImage != nil)
        }
    }
}
