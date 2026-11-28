import ArgumentParser
import Foundation
import SpoolKit

struct Auth: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Sign in, check sign-in status, or sign out.",
        subcommands: [Login.self, Status.self, Logout.self]
    )
}

struct Login: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Sign in with your browser.")

    @Option(name: .customLong("client-id"), help: "Your Yoto developer client ID (saved for next time).")
    var clientID: String?

    func run() async throws {
        do {
            var env = LiveEnvironment.make()
            let clientID = try resolveClientID(env)
            env.clientID = clientID
            let manager = try env.tokenManager()
            let flow = LoginFlow(config: AuthConfig(clientID: clientID), receiver: LoopbackReceiver(),
                                 tokens: manager, openURL: Browser.open)
            Console.out("Opening your browser to sign in…")
            let tokens = try await flow.run()
            Console.out("Signed in. Token valid until \(formatted(tokens.expiresAt)).")
        } catch {
            throw Console.fail(error)
        }
    }

    /// Flag, then environment/config, then an interactive prompt. Never echoes the ID.
    private func resolveClientID(_ env: LiveEnvironment) throws -> String {
        if let clientID {
            let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw SpoolError.missingClientID }
            try ClientIDResolver.save(trimmed, configURL: env.paths.config)
            return trimmed
        }
        if let existing = env.clientID { return existing }
        Console.out("Yoto client ID: ", terminator: "")
        let entered = (readLine() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entered.isEmpty else { throw SpoolError.missingClientID }
        try ClientIDResolver.save(entered, configURL: env.paths.config)
        return entered
    }
}

struct Status: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show whether you are signed in.")

    func run() async throws {
        let tokens: TokenSet?
        do {
            tokens = try await LiveEnvironment.make().tokenManager().status()
        } catch SpoolError.missingClientID {
            Console.out(SpoolError.missingClientID.description)
            throw ExitCode(1)
        } catch {
            throw Console.fail(error)
        }
        guard let tokens else {
            Console.out("Not signed in.")
            throw ExitCode(1)
        }
        if tokens.isExpired(now: Date(), leeway: 0) {
            Console.out("Signed in (access token expired \(formatted(tokens.expiresAt)); it refreshes on next use).")
        } else {
            Console.out("Signed in (token valid until \(formatted(tokens.expiresAt))).")
        }
    }
}

struct Logout: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Sign out and delete stored tokens.")

    func run() async throws {
        do {
            // Deleting tokens needs no client ID.
            try LiveEnvironment.make().tokenStore.delete()
            Console.out("Signed out.")
        } catch {
            throw Console.fail(error)
        }
    }
}

private func formatted(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
}

/// Opens URLs in the default browser via `/usr/bin/open`. Not unit tested.
enum Browser {
    @Sendable static func open(_ url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [url.absoluteString]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "Could not open the browser."])
        }
    }
}
