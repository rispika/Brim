import Foundation

public enum MacModelDisplayName {
    public static let current = resolve(model: systemString("hw.model"), chip: systemString("machdep.cpu.brand_string"))

    public static func resolve(model: String?, chip: String?) -> String {
        let chip = chip?.trimmingCharacters(in: .whitespacesAndNewlines)
        let chipName = chip.flatMap { $0.isEmpty ? nil : $0 }
        guard let model, !model.isEmpty else { return chipName ?? "Mac" }

        let configuration: (name: String, chip: String)
        switch model {
        case "MacBookAir10,1": configuration = ("MacBook Air 13\"", "M1")
        case "MacBookPro17,1": configuration = ("MacBook Pro 13\"", "M1")
        case "MacBookPro18,1", "MacBookPro18,2": configuration = ("MacBook Pro 16\"", "M1 Pro/Max")
        case "MacBookPro18,3", "MacBookPro18,4": configuration = ("MacBook Pro 14\"", "M1 Pro/Max")
        case "Mac14,2": configuration = ("MacBook Air 13\"", "M2")
        case "Mac14,15": configuration = ("MacBook Air 15\"", "M2")
        case "Mac14,7": configuration = ("MacBook Pro 13\"", "M2")
        case "Mac14,5", "Mac14,9": configuration = ("MacBook Pro 14\"", "M2 Pro/Max")
        case "Mac14,6", "Mac14,10": configuration = ("MacBook Pro 16\"", "M2 Pro/Max")
        case "Mac15,3": configuration = ("MacBook Pro 14\"", "M3")
        case "Mac15,6", "Mac15,8", "Mac15,10": configuration = ("MacBook Pro 14\"", "M3 Pro/Max")
        case "Mac15,7", "Mac15,9", "Mac15,11": configuration = ("MacBook Pro 16\"", "M3 Pro/Max")
        case "Mac15,12": configuration = ("MacBook Air 13\"", "M3")
        case "Mac15,13": configuration = ("MacBook Air 15\"", "M3")
        case "Mac16,1": configuration = ("MacBook Pro 14\"", "M4")
        case "Mac16,6", "Mac16,8": configuration = ("MacBook Pro 14\"", "M4 Pro/Max")
        case "Mac16,5", "Mac16,7": configuration = ("MacBook Pro 16\"", "M4 Pro/Max")
        case "Mac16,12": configuration = ("MacBook Air 13\"", "M4")
        case "Mac16,13": configuration = ("MacBook Air 15\"", "M4")
        case "Mac17,2": configuration = ("MacBook Pro 14\"", "M5")
        case "Mac17,3": configuration = ("MacBook Air 13\"", "M5")
        case "Mac17,4": configuration = ("MacBook Air 15\"", "M5")
        case "Mac17,7", "Mac17,9", "Mac17,11", "Mac17,13": configuration = ("MacBook Pro 14\"", "M5 Pro/Max")
        case "Mac17,6", "Mac17,8", "Mac17,10", "Mac17,12": configuration = ("MacBook Pro 16\"", "M5 Pro/Max")
        default:
            return [chipName ?? "Mac", model].compactMap { $0 }.joined(separator: " · ")
        }
        return "\(configuration.name) (\(chipName ?? configuration.chip)) · \(model)"
    }

    static func systemString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}
