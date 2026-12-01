import Foundation
import Testing
import SpoolKit
@testable import SpoolCLI

@Suite struct ConsoleTests {
    private struct Shape: Decodable { var cards: [String] }

    @Test func spoolErrorsUseTheirDescription() {
        #expect(Console.message(for: SpoolError.notSignedIn) == "Not signed in, run `spool auth login`.")
    }

    @Test func decodingErrorsKeepTheirDetail() throws {
        let error = try #require(throws: DecodingError.self) {
            try JSONDecoder().decode(Shape.self, from: Data(#"{"items": []}"#.utf8))
        }
        let message = Console.message(for: error)
        #expect(message == String(describing: error))
        #expect(message.contains("cards"))
    }

    @Test func otherErrorsUseLocalizedDescription() {
        let error = URLError(.notConnectedToInternet)
        #expect(Console.message(for: error) == error.localizedDescription)
    }
}
