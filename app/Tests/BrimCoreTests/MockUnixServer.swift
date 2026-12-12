import Darwin
import Dispatch
import Foundation
import os

struct MockRequest: Sendable {
    let startLine: String
    let headers: [String: String]
    let body: Data
}

struct MockConnection: Sendable {
    fileprivate let fd: Int32

    func readRequest() throws -> MockRequest {
        var buffer = Data()
        let delimiter = Data("\r\n\r\n".utf8)
        while buffer.range(of: delimiter) == nil {
            try receive(into: &buffer)
        }
        guard let boundary = buffer.range(of: delimiter) else { throw MockError.invalidRequest }
        let lines = String(decoding: buffer[..<boundary.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { throw MockError.invalidRequest }
            headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        let length = headers["content-length"].flatMap(Int.init) ?? 0
        while buffer.count - boundary.upperBound < length {
            try receive(into: &buffer)
        }
        return MockRequest(startLine: lines[0], headers: headers,
                           body: Data(buffer[boundary.upperBound..<(boundary.upperBound + length)]))
    }

    private func receive(into buffer: inout Data) throws {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = recv(fd, &bytes, bytes.count, 0)
        guard count > 0 else { throw MockError.invalidRequest }
        buffer.append(contentsOf: bytes.prefix(count))
    }

    func write(_ string: String) throws {
        let bytes = Array(string.utf8)
        try bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var cursor = 0
            while cursor < buffer.count {
                let count = send(fd, base.advanced(by: cursor), buffer.count - cursor, 0)
                guard count > 0 else { throw MockError.posix(errno) }
                cursor += count
            }
        }
    }

    func writeResponse(_ body: String, status: String = "200 OK") throws {
        try write("HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)")
    }

    func writeChunk(_ content: String) throws {
        try write("\(String(content.utf8.count, radix: 16));key=value\r\n\(content)\r\n")
    }

    func waitForPeerClose() -> Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, 0) == 0
    }
}

enum MockError: Error {
    case posix(Int32)
    case invalidRequest
    case conditionTimedOut
}

final class MockUnixServer: Sendable {
    private struct State {
        var stopped = false
        var clients: Set<Int32> = []
    }

    private let path: String
    private let source: any DispatchSourceRead
    private let acceptQueue = DispatchQueue(label: "BrimCoreTests.accept")
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(path: String, handler: @escaping @Sendable (MockConnection) throws -> Void) throws {
        self.path = path
        var address = sockaddr_un()
        let bytes = path.utf8CString
        precondition(bytes.count < 90)
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let addressLength = socklen_t(address.sun_len)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            bytes.withUnsafeBytes { destination.copyBytes(from: $0) }
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MockError.posix(errno) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, addressLength) }
        }
        guard result == 0 else {
            let code = errno
            close(fd)
            throw MockError.posix(code)
        }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0, listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw MockError.posix(code)
        }

        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            while let self, !self.state.withLock({ $0.stopped }) {
                let client = accept(fd, nil, nil)
                if client < 0 { return }
                self.serve(client, handler: handler)
            }
        }
        source.activate()
    }

    deinit { stop() }

    func stop() {
        let shouldUnlink = state.withLock { state in
            guard !state.stopped else { return false }
            state.stopped = true
            for client in state.clients { shutdown(client, SHUT_RDWR) }
            return true
        }
        if shouldUnlink {
            source.cancel()
            unlink(path)
        }
    }

    private func serve(_ fd: Int32, handler: @escaping @Sendable (MockConnection) throws -> Void) {
        let accepted = state.withLock { state in
            guard !state.stopped else { return false }
            state.clients.insert(fd)
            return true
        }
        guard accepted else {
            close(fd)
            return
        }
        let state = self.state
        DispatchQueue.global(qos: .utility).async {
            defer {
                state.withLock {
                    $0.clients.remove(fd)
                    close(fd)
                }
            }
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            // Some systems inherit O_NONBLOCK from the listener.
            _ = fcntl(fd, F_SETFL, 0)
            try? handler(MockConnection(fd: fd))
        }
    }
}

func temporarySocketPath() -> String {
    "/tmp/brim-\(UUID().uuidString).sock"
}

func waitUntil(isolation: isolated (any Actor)? = #isolation, _ condition: () -> Bool) async throws {
    // SwiftUI layout tests can monopolize MainActor for several seconds. Count
    // chances to observe progress so a delayed resumption cannot exhaust the wait.
    for _ in 0..<300 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    guard condition() else { throw MockError.conditionTimedOut }
}
