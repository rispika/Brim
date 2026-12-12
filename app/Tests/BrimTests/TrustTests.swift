import Foundation
import BrimCore
import Testing
@testable import Brim

struct TrustTests {
    @Test func expectedDaemonVersionMatchesSource() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let version = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        #expect(BrimRelease.expectedDaemonVersion == version)
    }

    @Test func versionComparison() {
        #expect(!BrimVersion.mismatch("1.1.0", "v1.1.0"))
        #expect(!BrimVersion.mismatch(nil, "dev"))
        #expect(BrimVersion.mismatch("1.1.0", "1.0.0"))
        #expect(BrimVersion.isNewer("v1.10.0", than: "1.9.1"))
        #expect(!BrimVersion.isNewer("v1.0.0", than: "1.1.0"))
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
