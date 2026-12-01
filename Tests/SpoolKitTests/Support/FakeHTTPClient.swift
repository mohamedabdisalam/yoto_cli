import Foundation
@testable import SpoolKit

/// Replays enqueued responses in order and records every request. Thread-safe.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    struct EmptyQueueError: Error {}

    private let lock = NSLock()
    private var queue: [HTTPResponse] = []
    private var recorded: [HTTPRequest] = []

    var requests: [HTTPRequest] {
        lock.withLock { recorded }
    }

    func enqueue(status: Int, json: String, headers: [String: String] = [:]) {
        enqueue(status: status, body: Data(json.utf8), headers: headers)
    }

    func enqueue(status: Int, body: Data = Data(), headers: [String: String] = [:]) {
        lock.withLock { queue.append(HTTPResponse(status: status, headers: headers, body: body)) }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try lock.withLock {
            recorded.append(request)
            guard !queue.isEmpty else { throw EmptyQueueError() }
            return queue.removeFirst()
        }
    }
}
