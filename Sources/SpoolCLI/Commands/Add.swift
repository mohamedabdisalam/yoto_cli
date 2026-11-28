import ArgumentParser
import Foundation
import SpoolKit

struct Add: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Make a new playlist from YouTube videos.")

    @Argument(help: "One or more YouTube video URLs.")
    var urls: [String]

    @Option(name: .customLong("new"), help: ArgumentHelp("Title of the new playlist.", valueName: "title"))
    var title: String

    @Flag(name: .customLong("dry-run"), help: "Resolve the videos and show the plan without uploading.")
    var dryRun = false

    @Option(name: .customLong("max-minutes"), help: "Longest video allowed, in minutes.")
    var maxMinutes = DurationCap.defaultMinutes

    func validate() throws {
        guard !urls.isEmpty else { throw ValidationError("Give at least one YouTube URL.") }
        guard maxMinutes >= 1 else { throw ValidationError("--max-minutes must be at least 1.") }
    }

    func run() async throws {
        do {
            let env = LiveEnvironment.make()
            TempSweeper.sweep(env.paths.temp, olderThan: 24 * 3600, now: Date())
            let pipeline = try env.addPipeline()
            let printer = EventPrinter(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
            let options = AddOptions(urls: urls, title: title, dryRun: dryRun, maxMinutes: maxMinutes)
            for try await event in pipeline.run(options) {
                if let line = printer.line(for: event) { Console.out(line) }
            }
        } catch {
            throw Console.fail(error)
        }
    }
}
