import Foundation

public struct ProcessResult: Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol ProcessRunner: Sendable {
    /// `executable` is a bare name resolved on PATH; throws `SpoolError.toolMissing` when not found.
    func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult
}

public struct LiveProcessRunner: ProcessRunner {
    public init() {}

    public func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult {
        guard let url = Self.resolve(executable) else {
            throw SpoolError.toolMissing(executable)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = url
            process.arguments = arguments
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err

            // Drain both pipes concurrently so a full pipe buffer cannot deadlock the child.
            let group = DispatchGroup()
            let box = OutputBox()
            for (pipe, isStdout) in [(out, true), (err, false)] {
                group.enter()
                DispatchQueue.global().async {
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    box.set(data, isStdout: isStdout)
                    group.leave()
                }
            }
            do {
                try process.run()
            } catch {
                // Closing the write ends lets the readers finish.
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().async {
                process.waitUntilExit()
                group.wait()
                let (stdout, stderr) = box.snapshot()
                continuation.resume(returning: ProcessResult(
                    exitCode: process.terminationStatus, stdout: stdout, stderr: stderr))
            }
        }
    }

    static func resolve(_ executable: String) -> URL? {
        let fm = FileManager.default
        if executable.contains("/") {
            return fm.isExecutableFile(atPath: executable) ? URL(fileURLWithPath: executable) : nil
        }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        for dir in path.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent(executable)
            if fm.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}

private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()

    func set(_ data: Data, isStdout: Bool) {
        lock.withLock { if isStdout { stdout = data } else { stderr = data } }
    }

    func snapshot() -> (Data, Data) {
        lock.withLock { (stdout, stderr) }
    }
}
