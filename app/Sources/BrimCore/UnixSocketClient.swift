import Darwin
import Dispatch
import Foundation
import os

struct UnixSocketClient: Sendable {
    let path: String
    private static let requestTimeout: Duration = .seconds(5)

    func request(method: String, resource: String, body: Data?) async throws -> Data {
        let cancellation = try SocketCancellation()
        return try await withTaskCancellationHandler {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try withResponse(method: method, resource: resource, body: body,
                                         cancellation: cancellation, streaming: false) { response in
                            try response.readAll()
                        }
                    })
                }
            }
            try Task.checkCancellation()
            return data
        } onCancel: {
            cancellation.cancel()
        }
    }

    func stream<Element: Sendable>(
        resource: String,
        consume: @escaping @Sendable (HTTPResponse, (Element) throws -> Void) throws -> Void
    ) -> SocketStream<Element> {
        let (stream, continuation) = AsyncThrowingStream<Element, Error>.makeStream(
            bufferingPolicy: .bufferingOldest(128)
        )
        let cancellation: SocketCancellation
        do {
            cancellation = try SocketCancellation()
        } catch {
            continuation.finish(throwing: error)
            return SocketStream(events: stream, cancel: {})
        }

        continuation.onTermination = { _ in cancellation.cancel() }
        DispatchQueue.global(qos: .utility).async {
            do {
                try withResponse(method: "GET", resource: resource, body: nil,
                                 cancellation: cancellation, streaming: true) { response in
                    try consume(response) { element in
                        switch continuation.yield(element) {
                        case .enqueued: break
                        case .dropped: throw transportError("The event stream exceeded its receive buffer.")
                        case .terminated: throw CancellationError()
                        @unknown default: throw transportError("Unable to deliver a daemon event.")
                        }
                    }
                }
                continuation.finish()
            } catch is CancellationError {
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        return SocketStream(events: stream, cancel: { cancellation.cancel() })
    }

    private func withResponse<Value>(
        method: String, resource: String, body: Data?, cancellation: SocketCancellation,
        streaming: Bool, perform: (HTTPResponse) throws -> Value
    ) throws -> Value {
        let deadline = ContinuousClock.now + Self.requestTimeout
        let socket = try UnixConnection(path: path, cancellation: cancellation, deadline: deadline)
        let accept = streaming ? "text/event-stream" : "application/json"
        let connection = streaming ? "keep-alive" : "close"
        var head = "\(method) \(resource) HTTP/1.1\r\nHost: unix\r\nConnection: \(connection)\r\nAccept: \(accept)\r\n"
        if let body {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        } else if method == "POST" || method == "DELETE" {
            head += "Content-Length: 0\r\n"
        }
        var request = Data((head + "\r\n").utf8)
        if let body { request.append(body) }
        try socket.write(request)

        let response = try HTTPResponse(socket: socket)
        if response.statusCode == 403 { throw DaemonConnectionError.permissionDenied }
        guard (200..<300).contains(response.statusCode) else {
            let data = try response.readAll()
            let message = (try? JSONDecoder().decode(String.self, from: data))
                ?? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw DaemonConnectionError.httpError(
                statusCode: response.statusCode,
                message: message.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: response.statusCode) : message
            )
        }
        if streaming {
            guard response.contentType?.split(separator: ";").first?
                .trimmingCharacters(in: .whitespaces).lowercased() == "text/event-stream" else {
                throw transportError("The daemon did not return an event stream.")
            }
            // The daemon sends a heartbeat every 30 seconds.
            socket.deadline = nil
        }
        return try perform(response)
    }
}

struct SocketStream<Element: Sendable>: Sendable {
    let events: AsyncThrowingStream<Element, Error>
    let cancel: @Sendable () -> Void
}

// The worker owns the socket. Cancellation closes the pipe's write end to wake
// poll without racing the worker's socket close or touching a reused descriptor.
private final class SocketCancellation: Sendable {
    let readFD: Int32
    private let writeFD: OSAllocatedUnfairLock<Int32?>

    init() throws {
        var descriptors = [Int32](repeating: -1, count: 2)
        guard pipe(&descriptors) == 0 else { throw socketError("pipe", errno) }
        do {
            try setCloseOnExec(descriptors[0])
            try setCloseOnExec(descriptors[1])
        } catch {
            Darwin.close(descriptors[0])
            Darwin.close(descriptors[1])
            throw error
        }
        readFD = descriptors[0]
        writeFD = OSAllocatedUnfairLock(initialState: descriptors[1])
    }

    deinit {
        cancel()
        Darwin.close(readFD)
    }

    func cancel() {
        writeFD.withLock { descriptor in
            if let descriptorToClose = descriptor {
                Darwin.close(descriptorToClose)
                descriptor = nil
            }
        }
    }

    func check() throws {
        if writeFD.withLock({ $0 == nil }) { throw CancellationError() }
    }
}

private final class UnixConnection {
    private let fd: Int32
    private let cancellation: SocketCancellation
    var deadline: ContinuousClock.Instant?

    init(path: String, cancellation: SocketCancellation, deadline: ContinuousClock.Instant) throws {
        try cancellation.check()
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count > 1, bytes.count <= MemoryLayout.size(ofValue: address.sun_path),
              !bytes.dropLast().contains(0) else {
            throw transportError("Invalid Unix socket path: \(path)")
        }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            bytes.withUnsafeBytes { destination.copyBytes(from: $0) }
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw socketError("socket", errno) }
        do {
            try setCloseOnExec(fd)
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw socketError("fcntl", errno) }
            var noSignal: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                throw socketError("setsockopt", errno)
            }
            try Self.connect(fd, to: &address, cancellation: cancellation, until: deadline)
        } catch {
            Darwin.close(fd)
            try cancellation.check()
            throw error
        }
        self.fd = fd
        self.cancellation = cancellation
        self.deadline = deadline
    }

    deinit { Darwin.close(fd) }

    func write(_ data: Data) throws {
        let limit = deadline ?? ContinuousClock.now + .seconds(5)
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count, let base = bytes.baseAddress {
                try Self.wait(fd, for: POLLOUT, cancellation: cancellation, until: limit)
                let count = send(fd, base.advanced(by: offset), bytes.count - offset, 0)
                if count > 0 {
                    offset += count
                } else if count == 0 {
                    throw transportError("The daemon socket closed during a write.")
                } else {
                    let code = errno
                    if code != EINTR && code != EAGAIN && code != EWOULDBLOCK {
                        throw socketError("send", code)
                    }
                }
            }
        }
    }

    func read() throws -> Data {
        let limit = deadline ?? ContinuousClock.now + .seconds(65)
        var data = Data(count: 8192)
        while true {
            try Self.wait(fd, for: POLLIN, cancellation: cancellation, until: limit)
            let count = data.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count >= 0 {
                data.count = count
                return data
            }
            let code = errno
            if code != EINTR && code != EAGAIN && code != EWOULDBLOCK {
                throw socketError("recv", code)
            }
        }
    }

    private static func connect(
        _ fd: Int32, to address: inout sockaddr_un, cancellation: SocketCancellation,
        until deadline: ContinuousClock.Instant
    ) throws {
        let addressLength = socklen_t(address.sun_len)
        while true {
            try cancellation.check()
            guard ContinuousClock.now < deadline else { throw transportError("The daemon socket timed out.") }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, addressLength)
                }
            }
            if result == 0 { return }
            let code = errno
            switch code {
            case EISCONN:
                return
            case EINPROGRESS, EALREADY, EINTR:
                try wait(fd, for: POLLOUT, cancellation: cancellation, until: deadline)
                var pending: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &pending, &length) == 0 else {
                    throw socketError("getsockopt", errno)
                }
                guard pending == 0 else { throw socketError("connect", pending) }
                return
            case EAGAIN:
                // A full listen backlog may reject the connection before it is queued.
                var wake = pollfd(fd: cancellation.readFD, events: Int16(POLLIN), revents: 0)
                let ready = poll(&wake, 1, 10)
                if ready > 0 { throw CancellationError() }
                if ready < 0, errno != EINTR { throw socketError("poll", errno) }
            default:
                throw socketError("connect", code)
            }
        }
    }

    private static func wait(
        _ fd: Int32, for events: Int32, cancellation: SocketCancellation, until deadline: ContinuousClock.Instant
    ) throws {
        var descriptors = [
            pollfd(fd: fd, events: Int16(events), revents: 0),
            pollfd(fd: cancellation.readFD, events: Int16(POLLIN), revents: 0),
        ]
        while true {
            try cancellation.check()
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { throw transportError("The daemon socket timed out.") }
            let parts = remaining.components
            let milliseconds = parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000
            let result = poll(&descriptors, nfds_t(descriptors.count), Int32(clamping: milliseconds + 1))
            if result > 0 {
                if descriptors[1].revents != 0 { throw CancellationError() }
                return
            }
            if result < 0 {
                let code = errno
                if code != EINTR && code != EAGAIN { throw socketError("poll", code) }
            }
        }
    }
}

private func setCloseOnExec(_ fd: Int32) throws {
    guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw socketError("fcntl", errno) }
}

private func socketError(_ operation: String, _ code: Int32) -> DaemonConnectionError {
    switch code {
    case ENOENT, ECONNREFUSED: .daemonNotRunning
    case EACCES, EPERM: .permissionDenied
    default: .transportError("\(operation): \(String(cString: strerror(code)))")
    }
}

func transportError(_ message: String) -> DaemonConnectionError {
    .transportError(message)
}

final class HTTPResponse {
    private enum Framing {
        case length(Int)
        case chunked
        case untilEOF
    }

    private let reader: HTTPReader
    private var framing: Framing
    private var chunkRemaining = 0
    private var needsChunkTerminator = false
    let statusCode: Int
    let contentType: String?

    fileprivate init(socket: UnixConnection) throws {
        let reader = HTTPReader(socket: socket)
        self.reader = reader

        var head = try reader.readHead()
        while (100..<200).contains(head.status) {
            guard head.status != 101 else { throw transportError("Unexpected HTTP protocol switch.") }
            head = try reader.readHead()
        }
        statusCode = head.status
        contentType = head.headers["content-type"]

        let length = head.headers["content-length"]
        if [204, 205, 304].contains(statusCode) {
            framing = .length(0)
        } else if let transfer = head.headers["transfer-encoding"] {
            guard transfer.lowercased() == "chunked", length == nil else {
                throw transportError("Unsupported HTTP transfer framing.")
            }
            framing = .chunked
        } else if let length {
            let values = length.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = values.first, !first.isEmpty, first.utf8.allSatisfy({ (48...57).contains($0) }),
                  let count = Int(first), values.allSatisfy({ $0 == first }) else {
                throw transportError("Invalid HTTP Content-Length.")
            }
            framing = .length(count)
        } else {
            framing = .untilEOF
        }
    }

    func readAll() throws -> Data {
        var body = Data()
        while let bytes = try nextBytes() {
            guard body.count + bytes.count <= 4 * 1024 * 1024 else {
                throw transportError("The daemon's HTTP response body is too large.")
            }
            body.append(bytes)
        }
        return body
    }

    func nextBytes() throws -> Data? {
        switch framing {
        case .length(let remaining):
            guard remaining > 0 else { return nil }
            guard let data = try reader.read(upTo: remaining) else { throw prematureEOF }
            framing = .length(remaining - data.count)
            return data
        case .untilEOF:
            return try reader.read(upTo: 8192)
        case .chunked:
            return try readChunkBytes()
        }
    }

    private func readChunkBytes() throws -> Data? {
        if chunkRemaining == 0 {
            if needsChunkTerminator {
                guard try reader.readLine().isEmpty else { throw transportError("Missing HTTP chunk terminator.") }
            }
            let header = try reader.readLine()
            let size = header.prefix { $0 != 59 } // Optional chunk extensions follow a semicolon.
            guard !size.isEmpty, size.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                  let length = Int(String(decoding: size, as: UTF8.self), radix: 16) else {
                throw transportError("Invalid HTTP chunk size.")
            }
            if length == 0 {
                _ = try reader.readFields()
                framing = .length(0)
                return nil
            }
            chunkRemaining = length
            needsChunkTerminator = true
        }
        guard let data = try reader.read(upTo: chunkRemaining) else { throw prematureEOF }
        chunkRemaining -= data.count
        return data
    }
}

private var prematureEOF: DaemonConnectionError {
    transportError("The daemon closed the socket before the HTTP response was complete.")
}

private final class HTTPReader {
    private let socket: UnixConnection
    private var buffer = Data()

    init(socket: UnixConnection) { self.socket = socket }

    func readHead() throws -> (status: Int, headers: [String: String]) {
        let statusLine = String(decoding: try readLine(), as: UTF8.self).split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, ["HTTP/1.1", "HTTP/1.0"].contains(statusLine[0]),
              statusLine[1].utf8.count == 3, let status = Int(statusLine[1]), (100...599).contains(status) else {
            throw transportError("Invalid HTTP response status line.")
        }
        return (status, try readFields())
    }

    func readFields() throws -> [String: String] {
        var headers: [String: String] = [:]
        var length = 0
        while true {
            let line = try readLine()
            if line.isEmpty { return headers }
            length += line.count + 2
            guard length <= 64 * 1024, let colon = line.firstIndex(of: 58), colon != line.startIndex else {
                throw transportError("Invalid or oversized HTTP headers.")
            }
            let name = String(decoding: line[..<colon], as: UTF8.self).lowercased()
            let value = String(decoding: line[line.index(after: colon)...], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            if let previous = headers[name] {
                headers[name] = previous + "," + value
            } else {
                headers[name] = value
            }
        }
    }

    func readLine() throws -> Data {
        while true {
            if let newline = buffer.firstIndex(of: 10) {
                let line = buffer[..<newline]
                guard line.count <= 8192, line.last == 13 else { throw transportError("Invalid HTTP line.") }
                buffer = buffer[buffer.index(after: newline)...]
                return line.dropLast()
            }
            guard buffer.count <= 8192 else { throw transportError("The daemon's HTTP line is too long.") }
            let data = try socket.read()
            guard !data.isEmpty else { throw prematureEOF }
            buffer.append(data)
        }
    }

    func read(upTo limit: Int) throws -> Data? {
        if buffer.isEmpty { buffer = try socket.read() }
        guard !buffer.isEmpty else { return nil }
        let count = min(limit, buffer.count)
        let bytes = buffer.prefix(count)
        buffer = buffer.dropFirst(count)
        return bytes
    }
}
