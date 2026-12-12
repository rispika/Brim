import AppKit
import BrimCore
import SwiftUI
import Testing
@testable import Brim

@MainActor
struct HealthShareCardTests {
    @Test(arguments: [
        (["MacBookAir10,1"], "MacBook Air 13\" (M1)"),
        (["MacBookPro17,1"], "MacBook Pro 13\" (M1)"),
        (["MacBookPro18,1", "MacBookPro18,2"], "MacBook Pro 16\" (M1 Pro/Max)"),
        (["MacBookPro18,3", "MacBookPro18,4"], "MacBook Pro 14\" (M1 Pro/Max)"),
        (["Mac14,2"], "MacBook Air 13\" (M2)"),
        (["Mac14,15"], "MacBook Air 15\" (M2)"),
        (["Mac14,7"], "MacBook Pro 13\" (M2)"),
        (["Mac14,5", "Mac14,9"], "MacBook Pro 14\" (M2 Pro/Max)"),
        (["Mac14,6", "Mac14,10"], "MacBook Pro 16\" (M2 Pro/Max)"),
        (["Mac15,3"], "MacBook Pro 14\" (M3)"),
        (["Mac15,6", "Mac15,8", "Mac15,10"], "MacBook Pro 14\" (M3 Pro/Max)"),
        (["Mac15,7", "Mac15,9", "Mac15,11"], "MacBook Pro 16\" (M3 Pro/Max)"),
        (["Mac15,12"], "MacBook Air 13\" (M3)"),
        (["Mac15,13"], "MacBook Air 15\" (M3)"),
        (["Mac16,1"], "MacBook Pro 14\" (M4)"),
        (["Mac16,6", "Mac16,8"], "MacBook Pro 14\" (M4 Pro/Max)"),
        (["Mac16,5", "Mac16,7"], "MacBook Pro 16\" (M4 Pro/Max)"),
        (["Mac16,12"], "MacBook Air 13\" (M4)"),
        (["Mac16,13"], "MacBook Air 15\" (M4)"),
        (["Mac17,2"], "MacBook Pro 14\" (M5)"),
        (["Mac17,3"], "MacBook Air 13\" (M5)"),
        (["Mac17,4"], "MacBook Air 15\" (M5)"),
        (["Mac17,6", "Mac17,8", "Mac17,10", "Mac17,12"], "MacBook Pro 16\" (M5 Pro/Max)"),
        (["Mac17,7", "Mac17,9", "Mac17,11", "Mac17,13"], "MacBook Pro 14\" (M5 Pro/Max)"),
    ])
    func knownMacModelNames(models: [String], expectedName: String) {
        for model in models {
            #expect(MacModelDisplayName.resolve(model: model, chip: nil) == "\(expectedName) · \(model)")
        }
    }

    @Test
    func macModelNameUsesTheActualChipAndFallsBackWithIncompleteData() {
        #expect(MacModelDisplayName.resolve(model: "Mac16,7", chip: "Apple M4 Pro") ==
                "MacBook Pro 16\" (Apple M4 Pro) · Mac16,7")
        #expect(MacModelDisplayName.resolve(model: "Mac99,1", chip: " Apple M9 \n") == "Apple M9 · Mac99,1")
        #expect(MacModelDisplayName.resolve(model: "Mac99,1", chip: " ") == "Mac · Mac99,1")
        #expect(MacModelDisplayName.resolve(model: nil, chip: "Apple M4") == "Apple M4")
        #expect(MacModelDisplayName.resolve(model: nil, chip: nil) == "Mac")
    }

    @Test(arguments: [
        (97, "Excellent", "极佳", HealthShareCardGrade.excellent),
        (90, "Excellent", "极佳", .excellent),
        (89, "Good", "良好", .good),
        (85, "Good", "良好", .good),
        (80, "Good", "良好", .good),
        (79, "Fair", "一般", .fair),
        (72, "Fair", "一般", .fair),
        (65, "Fair", "一般", .fair),
        (64, "Replace soon", "建议更换", .replaceSoon),
        (58, "Replace soon", "建议更换", .replaceSoon),
    ])
    func healthGradeUsesDashboardLabelsAndColors(
        health: Int, english: String, chinese: String, expected: HealthShareCardGrade
    ) {
        let grade = HealthShareCardGrade(health: health)
        #expect(grade == expected)
        #expect(grade.label(BrimL10n(language: .english)) == english)
        #expect(grade.label(BrimL10n(language: .simplifiedChinese)) == chinese)

        for scheme in [ColorScheme.light, .dark] {
            let expectedColor: Color = switch expected {
            case .excellent: BrimPalette.charging(for: scheme)
            case .good: BrimPalette.sailing(for: scheme)
            case .fair: BrimPalette.discharge(for: scheme)
            case .replaceSoon: BrimPalette.fault(for: scheme)
            case .unavailable: BrimPalette.neutral()
            }
            #expect(grade.color(for: scheme) == expectedColor)
        }
    }

    @Test(arguments: HealthShareCardSheet.CardStyle.allCases, [AppLanguage.english, .simplifiedChinese])
    func cardRendersInBothStylesAndLanguages(
        style: HealthShareCardSheet.CardStyle, language: AppLanguage
    ) throws {
        var card = try makeCard(style: style, language: language)
        card.includeInsights = true
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3

        let image = try #require(renderer.cgImage)
        #expect(image.width == 1560)
        #expect(image.height == 1506)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        #expect(!png.isEmpty)
    }

    @Test
    func nominalHealthAndWearShowAvailableReadings() throws {
        #expect(try makeCard().nominalHealthAndWear == "100% · 2.5%")
        #expect(try makeCard(wear: nil).nominalHealthAndWear == "macOS Health 100%")
        #expect(try makeCard(language: .simplifiedChinese, nominal: nil, wear: 0).nominalHealthAndWear == "损耗 0.0%")
        #expect(try makeCard(nominal: 0, wear: nil).nominalHealthAndWear == "—")
    }

    @Test
    func clipboardWritesOnlyImageFormats() throws {
        let renderer = ImageRenderer(content: try makeCard())
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("Previous clipboard contents", forType: .string)

        #expect(HealthShareCardClipboard.write(png: png, bitmap: bitmap, to: pasteboard))
        let item = try #require(pasteboard.pasteboardItems?.first)
        #expect(Set(item.types) == [.png, .tiff])
        #expect(item.data(forType: .png) == png)
        #expect(pasteboard.string(forType: .string) == nil)

        let tiff = try #require(item.data(forType: .tiff))
        let decoded = try #require(NSBitmapImageRep(data: tiff))
        #expect(decoded.pixelsWide == bitmap.pixelsWide)
        #expect(decoded.pixelsHigh == bitmap.pixelsHigh)
    }

    private func makeCard(
        style: HealthShareCardSheet.CardStyle = .light, language: AppLanguage = .english,
        nominal: Int? = 100, wear: Double? = 2.5
    ) throws -> HealthShareCardView {
        let snapshot = try JSONDecoder().decode(TelemetrySnapshot.self, from: Data("""
        {
            "state": {
                "upperLimit":80,"lowerLimit":75,"chargeControlMode":"legacy","version":"test","updatedAt":"",
                "capabilities":{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,
                    "magSafeLED":false,"adapterControl":true,"calibration":true},
                "smart":{"active":"","paused":false,"wiFiMissing":false,"remind":false,"bottleneck":false,
                    "deficit":false,"input":0,"load":0,"lastFull":0,"days":30,"drift":5,
                    "savedSeconds":2592000,"heatEvents":1234}
            },
            "power": {
                "Adapter": {"InputVoltage": 20.1, "InputAmperage": 3.3, "RatedWatts": 67},
                "Battery": {
                    "CycleCount": 35, "DesignCycleCount": 1000, "MaxCapacity": 8365,
                    "DesignCapacity": 8579, "CellVoltagesMV": [4112, 4108, 4104],
                    "CellImbalanceMV": 8, "InternalResistanceMOhm": 58,
                    "Manufacturer": "Sunwoda", "Serial": "EXAMPLE123",
                    "LifetimeOperatingMinutes": 17280, "LifetimeMinTempC": 12, "LifetimeMaxTempC": 40
                },
                "Calculations": {
                    "ACPower": 67, "BatteryPower": 18.4, "SystemPower": 48.6,
                    "HealthByMaxCapacity": 97,
                    "HealthByNominalCapacity": \(nominal.map(String.init) ?? "null"),
                    "WearPercent": \(wear.map { String($0) } ?? "null")
                }
            }
        }
        """.utf8))
        return HealthShareCardView(
            snapshot: snapshot, strings: BrimL10n(language: language), temperatureUnit: .celsius,
            style: style, hidesSerial: true,
            machineName: MacModelDisplayName.resolve(model: "Mac16,7", chip: "Apple M4 Pro")
        )
    }
}
