import Foundation
import IOKit

public struct Departure: Sendable, Equatable {
    public static let keywords = "航班, 高铁, 出差, 外出, 机场, Flight, Travel, Onsite, Offsite"
    public let id: String
    public let title: String
    public let start: Date

    public init(identifier: String, title: String, start: Date, isAllDay: Bool = false, calendar: Calendar = .current) {
        id = identifier + "-" + String(Int(start.timeIntervalSince1970))
        self.title = title
        self.start = isAllDay ? (calendar.date(bySettingHour: 8, minute: 30, second: 0, of: start) ?? start) : start
    }

    public func readyBy(now: Date) -> Date {
        let early = start.addingTimeInterval(-1800)
        return early > now.addingTimeInterval(60) ? early : start
    }

    public static func suggestion(_ events: [Departure], keywords: String, now: Date, hours: Int,
                                  ignored: Set<String>, limit: Int, hasPlan: Bool) -> Departure? {
        guard limit < 100, !hasPlan else { return nil }
        let words = keywords.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let end = now.addingTimeInterval(Double(hours) * 3600)
        return events.filter { event in
            event.start > now.addingTimeInterval(60) && event.start <= end && !ignored.contains(event.id)
                && words.contains { event.title.localizedCaseInsensitiveContains($0) }
        }.min { $0.start < $1.start }
    }
}

public struct PeripheralBattery: Sendable, Hashable {
    public enum Part: String, Sendable { case device, left, right, chargingCase }
    public let name: String
    public let part: Part
    public let percent: Int
    public func isLow(threshold: Int) -> Bool { percent < threshold }

    public static func parse(_ properties: [String: Any]) -> [Self] {
        guard properties["Connected"] as? Bool != false, properties["IsConnected"] as? Bool != false,
              properties["Built-In"] as? Bool != true,
              let name = (properties["Product"] ?? properties["DeviceName"] ?? properties["Name"]) as? String,
              !name.isEmpty else { return [] }
        if let transport = properties["Transport"] as? String,
           !transport.lowercased().contains("bluetooth"), transport != "BLE" { return [] }
        let keys: [(Part, [String])] = [
            (.left, ["BatteryPercentLeft", "BatteryLevelLeft", "device_batteryLevelLeft"]),
            (.right, ["BatteryPercentRight", "BatteryLevelRight", "device_batteryLevelRight"]),
            (.chargingCase, ["BatteryPercentCase", "BatteryLevelCase", "device_batteryLevelCase"]),
            (.device, ["BatteryPercent", "BatteryLevel", "BatteryPercentSingle", "device_batteryLevelMain"])
        ]
        var result: [Self] = []
        for (part, aliases) in keys {
            if part == .device && !result.isEmpty { break }
            for key in aliases {
                guard let raw = properties[key] else { continue }
                if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { continue }
                let value = String(describing: raw).trimmingCharacters(in: CharacterSet(charactersIn: " %"))
                guard let percent = Int(value), (0...100).contains(percent) else { continue }
                result.append(Self(name: name, part: part, percent: percent))
                break
            }
        }
        return result
    }

    public static func connectedDevices(_ data: Data) -> [Self] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let radios = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var result: [Self] = []
        for radio in radios {
            for device in radio["device_connected"] as? [[String: [String: Any]]] ?? [] {
                for (name, var attributes) in device {
                    attributes["Product"] = name
                    result += parse(attributes)
                }
            }
        }
        return result
    }

    public static func sample() async -> [Self] {
        await Task.detached(priority: .utility) {
            var readings: [Self] = []
            for service in ["AppleDeviceManagementHIDEventService", "AppleBluetoothHIDKeyboard",
                            "AppleBluetoothHIDMouse", "IOBluetoothDevice", "IOHIDDevice"] {
                var iterator: io_iterator_t = 0
                guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &iterator) == 0 else { continue }
                defer { IOObjectRelease(iterator) }
                while case let entry = IOIteratorNext(iterator), entry != 0 {
                    defer { IOObjectRelease(entry) }
                    var values: Unmanaged<CFMutableDictionary>?
                    guard IORegistryEntryCreateCFProperties(entry, &values, kCFAllocatorDefault, 0) == 0,
                          let properties = values?.takeRetainedValue() as? [String: Any] else { continue }
                    if service == "IOHIDDevice" && properties["Transport"] == nil { continue }
                    readings += parse(properties)
                }
            }
            // Audio devices may expose separate bud and case readings only in Bluetooth System Information.
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "5"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                readings = connectedDevices(pipe.fileHandleForReading.readDataToEndOfFile()) + readings
                process.waitUntilExit()
            }
            var seen = Set<String>()
            let split = Set(readings.filter { $0.part != .device }.map(\.name))
            return readings.filter {
                ($0.part != .device || !split.contains($0.name)) && seen.insert($0.name + "/" + $0.part.rawValue).inserted
            }.sorted { $0.name < $1.name }
        }.value
    }
}
