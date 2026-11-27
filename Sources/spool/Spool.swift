import ArgumentParser
import SpoolKit

@main
struct Spool: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "spool",
        abstract: "Turn YouTube videos into playlists."
    )

    func run() async throws {
        print(Spool.helpMessage())
    }
}
