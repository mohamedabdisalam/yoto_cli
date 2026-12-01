import ArgumentParser
import Foundation
import SpoolKit

struct Add: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Make a new playlist, or add to one, from YouTube videos.")

    @Argument(help: "One or more YouTube video URLs.")
    var urls: [String]

    @Option(name: .customLong("new"), help: ArgumentHelp("Title of the new playlist.", valueName: "title"))
    var title: String?

    @Option(name: .customLong("to"), help: ArgumentHelp("Playlist title or card ID to add to.", valueName: "playlist"))
    var to: String?

    @Flag(name: .customLong("dry-run"), help: "Resolve the videos and show the plan without uploading.")
    var dryRun = false

    @Option(name: .customLong("max-minutes"), help: "Longest video allowed, in minutes.")
    var maxMinutes = DurationCap.defaultMinutes

    func validate() throws {
        guard !urls.isEmpty else { throw ValidationError("Give at least one YouTube URL.") }
        if title != nil && to != nil { throw ValidationError("Give either --new or --to, not both.") }
        if title == nil && to == nil {
            throw ValidationError("Give --new \"<title>\" to make a playlist or --to <playlist> to add to one.")
        }
        guard maxMinutes >= 1 else { throw ValidationError("--max-minutes must be at least 1.") }
    }

    func run() async throws {
        do {
            let env = LiveEnvironment.make()
            TempSweeper.sweep(env.paths.temp, olderThan: 24 * 3600, now: Date())
            let pipeline = env.addPipeline()
            let target: AddTarget = if let to { .existing(query: to) } else { .new(title: title ?? "") }
            let printer = EventPrinter(title: (title ?? to ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            let options = AddOptions(urls: urls, target: target, dryRun: dryRun, maxMinutes: maxMinutes)
            for try await event in pipeline.run(options) {
                if let line = printer.line(for: event) { Console.out(line) }
            }
        } catch {
            throw Console.fail(error)
        }
    }
}
