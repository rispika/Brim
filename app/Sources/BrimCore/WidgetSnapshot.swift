import Foundation

/// Only these non-identifying fields cross the App Group boundary.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public let date: Date
    public let charge, limit: Int
    public let plugged: Bool
    public init(date: Date, charge: Int, limit: Int, plugged: Bool) {
        self.date = date
        self.charge = charge
        self.limit = limit
        self.plugged = plugged
    }

    public static var sharedURL: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "BrimAppGroup") as? String,
              !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("brim-widget.json")
    }

    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    static func publish(_ state: TelemetryState) {
        guard let url = sharedURL, let charge = state.currentCharge, let plugged = state.pluggedIn else { return }
        try? Self(date: .now, charge: charge, limit: state.upperLimit, plugged: plugged).write(to: url)
    }
}
