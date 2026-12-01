import Foundation

public struct DaemonClient: Sendable {
    public static let defaultSocketPath = "/var/run/brim.sock"
    public let socketPath: String
    private let socket: UnixSocketClient

    public init(socketPath: String? = nil) {
        let environmentPath = ProcessInfo.processInfo.environment["BRIM_SOCKET_PATH"]
        let resolvedPath = socketPath ?? environmentPath.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultSocketPath
        self.socketPath = resolvedPath
        socket = UnixSocketClient(path: resolvedPath)
    }

    public func fetchTelemetry() async throws -> TelemetrySnapshot {
        let data = try await socket.request(method: "GET", resource: "/telemetry", body: nil)
        return try decode(TelemetrySnapshot.self, from: data)
    }

    public func setLimit(_ limit: Int) async throws -> String {
        try await mutate(method: "PUT", resource: "/limit", body: JSONEncoder().encode(limit))
    }

    public func setLowerLimitDelta(_ delta: Int) async throws -> String {
        try await mutate(method: "PUT", resource: "/lower-limit-delta", body: JSONEncoder().encode(delta))
    }

    public func chargeOnceToFull() async throws -> String {
        try await mutate(method: "POST", resource: "/charge-once/full")
    }

    public func cancelChargeOnce() async throws -> String {
        try await mutate(method: "POST", resource: "/charge-once/cancel")
    }

    public func setAdapter(enabled: Bool) async throws -> String {
        try await mutate(method: "PUT", resource: "/adapter", body: JSONEncoder().encode(enabled))
    }

    public func eventStream() -> AsyncThrowingStream<DaemonEvent, Error> {
        socket.stream(resource: "/event") { response, emit in
            try parseEvents(response) { update in
                if case .event(let event) = update { try emit(event) }
            }
        }.events
    }

    func eventUpdates() -> SocketStream<EventUpdate> {
        socket.stream(resource: "/event") { response, emit in
            try emit(.opened)
            try parseEvents(response, emit: emit)
        }
    }

    private func mutate(method: String, resource: String, body: Data? = nil) async throws -> String {
        let data = try await socket.request(method: method, resource: resource, body: body)
        return try decode(String.self, from: data)
    }
}

enum EventUpdate: Sendable {
    case opened
    case retry(Duration)
    case event(DaemonEvent)
}

private func parseEvents(_ response: HTTPResponse, emit: (EventUpdate) throws -> Void) throws {
    var parser = EventParser()
    while let bytes = try response.nextBytes() {
        try parser.append(bytes, emit: emit)
    }
}

private struct EventParser {
    private let maximumSize = 256 * 1024
    private var line = Data()
    private var data = Data()
    private var name = ""
    private var skipLF = false
    private var firstLine = true

    mutating func append(_ bytes: Data, emit: (EventUpdate) throws -> Void) throws {
        for byte in bytes {
            if skipLF {
                skipLF = false
                if byte == 10 { continue }
            }
            if byte == 10 || byte == 13 {
                skipLF = byte == 13
                try parseLine(emit: emit)
                line.removeAll(keepingCapacity: true)
            } else {
                guard line.count < maximumSize else { throw transportError("An event stream line is too large.") }
                line.append(byte)
            }
        }
    }

    private mutating func parseLine(emit: (EventUpdate) throws -> Void) throws {
        var bytes = line[...]
        if firstLine {
            firstLine = false
            if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes = bytes.dropFirst(3) }
        }
        if bytes.isEmpty {
            if !data.isEmpty {
                try emit(.event(DaemonEvent(event: name.isEmpty ? "message" : name, data: data.dropLast())))
                data = Data()
            }
            name = ""
            return
        }

        let colon = bytes.firstIndex(of: 58) ?? bytes.endIndex
        var value = bytes[colon...]
        if !value.isEmpty { value = value.dropFirst() }
        if value.first == 32 { value = value.dropFirst() }
        switch String(decoding: bytes[..<colon], as: UTF8.self) {
        case "event":
            name = String(decoding: value, as: UTF8.self)
        case "data":
            guard data.count + value.count < maximumSize else {
                throw transportError("An event stream frame is too large.")
            }
            data.append(contentsOf: value)
            data.append(10)
        case "retry":
            if !value.isEmpty, value.allSatisfy({ (48...57).contains($0) }),
               let milliseconds = Int64(String(decoding: value, as: UTF8.self)) {
                try emit(.retry(.milliseconds(milliseconds)))
            }
        default:
            break
        }
    }
}
