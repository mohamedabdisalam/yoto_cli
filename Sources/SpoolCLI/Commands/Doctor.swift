import ArgumentParser
import Foundation
import SpoolKit

struct DoctorCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "doctor",
                                                    abstract: "Check that spool's tools and sign-in are ready.")

    func run() async throws {
        let env = LiveEnvironment.make()
        let signedIn = ((try? env.tokenStore.load()) ?? nil) != nil
        let report = await Doctor.check(runner: env.runner, now: Date(),
                                        clientIDPresent: env.clientID != nil, signedIn: signedIn)
        DoctorPrinter.lines(for: report).forEach { Console.out($0) }
        if !DoctorPrinter.isHealthy(report) { throw ExitCode(1) }
    }
}
