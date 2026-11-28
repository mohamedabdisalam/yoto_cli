import ArgumentParser
import SpoolKit

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ls", abstract: "List your playlists.")

    func run() async throws {
        do {
            let cards = try await LiveEnvironment.make().yotoClient().listMine()
            if cards.isEmpty {
                Console.out("No playlists yet.")
            }
            for card in cards {
                Console.out("\(card.cardId)  \(card.title)")
            }
        } catch {
            throw Console.fail(error)
        }
    }
}
