import Testing
@testable import SpoolKit

@Suite struct PlaylistFinderTests {
    let cards = [
        CardSummary(cardId: "c1", title: "JoJo ThanksGiving"),
        CardSummary(cardId: "c2", title: "Bedtime"),
        CardSummary(cardId: "c3", title: "Bedtime"),
    ]

    @Test func findsByCardId() throws {
        #expect(try PlaylistFinder.find("c2", in: cards).cardId == "c2")
    }

    @Test func findsByTrimmedTitle() throws {
        #expect(try PlaylistFinder.find(" JoJo ThanksGiving ", in: cards).cardId == "c1")
    }

    @Test func titleMatchIsCaseSensitive() {
        #expect(throws: SpoolError.playlistNotFound("jojo thanksgiving")) {
            try PlaylistFinder.find("jojo thanksgiving", in: cards)
        }
    }

    @Test func sharedTitleIsAmbiguous() {
        #expect(throws: SpoolError.playlistAmbiguous([cards[1], cards[2]])) {
            try PlaylistFinder.find("Bedtime", in: cards)
        }
    }

    @Test func cardIdBeatsTitle() throws {
        let tricky = cards + [CardSummary(cardId: "c9", title: "c1")]
        #expect(try PlaylistFinder.find("c1", in: tricky).cardId == "c1")
    }
}
