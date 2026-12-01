import Foundation
@testable import SpoolKit

/// Returns stubbed results for matching invocations and records every call. Thread-safe.
/// The first stub whose executable and `matching` predicate fit wins.
final class FakeProcessRunner: ProcessRunner, @unchecked Sendable {
    struct Call: Equatable {
        var executable: String
        var arguments: [String]
    }

    private struct Stub {
        var executable: String
        var matching: @Sendable ([String]) -> Bool
        var handler: @Sendable ([String]) async throws -> ProcessResult
    }

    private let lock = NSLock()
    private var stubs: [Stub] = []
    private var recorded: [Call] = []

    var calls: [Call] {
        lock.withLock { recorded }
    }

    func stub(
        _ executable: String,
        matching: @escaping @Sendable ([String]) -> Bool = { _ in true },
        result: ProcessResult
    ) {
        stub(executable, matching: matching) { _ in result }
    }

    func stub(
        _ executable: String,
        matching: @escaping @Sendable ([String]) -> Bool = { _ in true },
        throwing error: any Error
    ) {
        stub(executable, matching: matching) { _ in throw error }
    }

    /// Runs `handler` with the arguments, e.g. to create output files or suspend at a known point.
    func stub(
        _ executable: String,
        matching: @escaping @Sendable ([String]) -> Bool = { _ in true },
        handler: @escaping @Sendable ([String]) async throws -> ProcessResult
    ) {
        lock.withLock { stubs.append(Stub(executable: executable, matching: matching, handler: handler)) }
    }

    func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult {
        let handler = lock.withLock {
            recorded.append(Call(executable: executable, arguments: arguments))
            return stubs.first(where: { $0.executable == executable && $0.matching(arguments) })?.handler
        }
        guard let handler else { throw SpoolError.toolMissing(executable) }
        return try await handler(arguments)
    }
}
