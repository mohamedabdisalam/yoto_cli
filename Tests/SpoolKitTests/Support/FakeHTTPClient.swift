import Foundation
@testable import SpoolKit

/// Replays enqueued responses in order and records every request. Thread-safe.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    struct EmptyQueueError: Error {}

    private let lock = NSLock()
    private var queue: [@Sendable ([HTTPRequest]) -> HTTPResponse] = []
    private var recorded: [HTTPRequest] = []

    var requests: [HTTPRequest] {
        lock.withLock { recorded }
    }

    func enqueue(status: Int, json: String, headers: [String: String] = [:]) {
        enqueue(status: status, body: Data(json.utf8), headers: headers)
    }

    func enqueue(status: Int, body: Data = Data(), headers: [String: String] = [:]) {
        let response = HTTPResponse(status: status, headers: headers, body: body)
        lock.withLock { queue.append { _ in response } }
    }

    /// Answers with a response built from every request recorded so far (including this one).
    func enqueue(_ respond: @escaping @Sendable ([HTTPRequest]) -> HTTPResponse) {
        lock.withLock { queue.append(respond) }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try lock.withLock {
            recorded.append(request)
            guard !queue.isEmpty else { throw EmptyQueueError() }
            return queue.removeFirst()(recorded)
        }
    }
}
