import ArgumentParser
import Foundation
import SpoolKit

/// Unbuffered terminal output, so prompts and progress lines appear in order.
enum Console {
    static func out(_ text: String, terminator: String = "\n") {
        FileHandle.standardOutput.write(Data((text + terminator).utf8))
    }

    static func err(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    /// Prints a user-facing message for `error` to stderr and returns the failing exit code.
    /// Messages come from `SpoolError.description`, which never includes tokens or the client ID.
    static func fail(_ error: any Error) -> any Error {
        if error is ExitCode { return error }
        let message = (error as? SpoolError)?.description ?? error.localizedDescription
        err("error: \(message)")
        return ExitCode.failure
    }
}
