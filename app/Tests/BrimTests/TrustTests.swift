import Foundation
import BrimCore
import Testing
@testable import Brim

struct TrustTests {
    @MainActor @Test func localizedReadyAndHealth() throws {
        let en = BrimL10n(isChinese: false), zh = BrimL10n(isChinese: true)
        let plan = try JSONDecoder().decode(ReadyPlan.self, from: Data(#"{"start":100,"deadline":200,"target":95}"#.utf8))
        #expect(ReadyCountdown(plan: plan, pluggedIn: false, strings: en).startStatus(at: plan.startDate) == "Plug in to start")
        #expect(ReadyCountdown(plan: plan, pluggedIn: true, strings: zh).startStatus(at: plan.dueDate) == "即将启动")
        #expect(en.weekdayNames.first == "Sunday")
        #expect(zh.weekdayNames.first == "星期日")
        func day(_ peak: Int) throws -> HealthDay {
            let data = Data("""
            {"day":1,"cycles":2,"capacity":3,"health":90,"highSeconds":0,"savedSeconds":0,"heatEvents":0,"mean":20,"peak":\(peak)}
            """.utf8)
            return try JSONDecoder().decode(HealthDay.self, from: data)
        }
        #expect(try day(0).temperatures(unit: .celsius, strings: en) == nil)
        #expect(try day(30).temperatures(unit: .fahrenheit, strings: zh) == "均温 / 峰值 68.0 °F / 86.0 °F")
    }

    @Test func localizedDiff() throws {
        let old = Data(#"{"heatProtectionThresholdC":35,"notifications":{"enabled":true}}"#.utf8)
        let new = Data(#"{"heatProtectionThresholdC":39,"notifications":{"enabled":false}}"#.utf8)
        let keys = ["heatProtectionThresholdC", "notifications"]
        let rows = try SettingsDiff(strings: .init(isChinese: true)).rows(keys, from: old, to: new)
        #expect(rows == ["高温保护阈值  35 °C → 39 °C", "通知 · 启用  开 → 关"])
        let english = try SettingsDiff(strings: .init(isChinese: false)).rows(keys, from: old, to: new)
        #expect(english.first == "Heat threshold  35 °C → 39 °C")
    }

    @Test func expectedDaemonVersionMatchesSource() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let version = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        #expect(BrimRelease.expectedDaemonVersion == version)
    }

    @Test func versionComparison() {
        #expect(!BrimVersion.mismatch("1.1.1", "v1.1.1"))
        #expect(!BrimVersion.mismatch(nil, "dev"))
        #expect(BrimVersion.mismatch("1.1.1", "1.0.0"))
        #expect(BrimVersion.isNewer("v1.10.0", than: "1.9.1"))
        #expect(!BrimVersion.isNewer("v1.0.0", than: "1.1.1"))
    }

    @Test func conflicts() {
        #expect(ChargingConflict.detect(names: ["dev.brim.daemon.plist", "battery"]) == [])
        #expect(ChargingConflict.detect(names: [
            "cc.chlc.batt.plist", "homebrew.mxcl.batt.plist", "com.davidwernhart.Helper.plist",
            "/Applications/BatFi.app/Contents/MacOS/BatFi", "com.apphousekitchen.aldente-pro.helper"
        ]) == [.batt, .brew, .aldente, .batfi])
    }

    @Test func confirmationIsOneShot() {
        var state = CalibrationConfirmation()
        let unsolicited = !state.resolve(true)
        #expect(unsolicited)
        state.request()
        let cancelled = !state.resolve(false)
        #expect(cancelled)
        state.request()
        let confirmed = state.resolve(true)
        #expect(confirmed)
        let repeated = !state.resolve(true)
        #expect(repeated)
    }

    @Test func protectionRoutes() {
        #expect(ProtectionItem.heat.section == .protection)
        #expect(ProtectionItem.sleep.section == .protection)
        #expect(ProtectionItem.discharge.section == .charging)
        #expect(ProtectionItem.sailing.section == .charging)
        #expect(ProtectionItem.paused.section == .charging)
    }
}
