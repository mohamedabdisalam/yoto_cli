import Foundation
@testable import SpoolKit

/// Returns stubbed results for matching invocations and records every call. Thread-safe.
final class FakeProcessRunner: ProcessRunner, @unchecked Sendable {
    struct Call: Equatable {
        var executable: String
        var arguments: [String]
    }

    private struct Stub {
        var executable: String
        var matching: @Sendable ([String]) -> Bool
        var result: Result<ProcessResult, any Error>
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
        lock.withLock { stubs.append(Stub(executable: executable, matching: matching, result: .success(result))) }
    }

    func stub(
        _ executable: String,
        matching: @escaping @Sendable ([String]) -> Bool = { _ in true },
        throwing error: any Error
    ) {
        lock.withLock { stubs.append(Stub(executable: executable, matching: matching, result: .failure(error))) }
    }

    func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult {
        let result: Result<ProcessResult, any Error> = lock.withLock {
            recorded.append(Call(executable: executable, arguments: arguments))
            if let stub = stubs.first(where: { $0.executable == executable && $0.matching(arguments) }) {
                return stub.result
            }
            return .failure(SpoolError.toolMissing(executable))
        }
        return try result.get()
    }
}
