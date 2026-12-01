import Testing
@testable import SpoolKit

@Suite struct SpoolErrorMessageTests {
    @Test func playlistNotFound() {
        #expect(SpoolError.playlistNotFound("Nope").description
            == #"No playlist called "Nope". Run "spool ls" to see your playlists."#)
    }

    @Test func playlistAmbiguous() {
        let cards = [CardSummary(cardId: "c2", title: "Bedtime"), CardSummary(cardId: "c3", title: "Bedtime")]
        #expect(SpoolError.playlistAmbiguous(cards).description == """
            More than one playlist is called "Bedtime":
              Bedtime (c2)
              Bedtime (c3)
            Run again with the card ID, e.g. --to c2.
            """)
    }

    @Test func nothingToAdd() {
        #expect(SpoolError.nothingToAdd.description == "Nothing to add: every video is already on the playlist.")
    }

    @Test func verifyFailed() {
        #expect(SpoolError.verifyFailed(cardId: "card1", backup: "/b/card1.json").description
            == "Saved, but playlist card1 doesn't look right afterwards. Check it in the Yoto app. A copy from before the change is at /b/card1.json.")
    }

    @Test func badPlaylist() {
        #expect(SpoolError.badPlaylist(cardId: "card1").description
            == "Playlist card1 came back in a shape spool doesn't understand; nothing was changed.")
    }

    @Test func updateUncertain() {
        #expect(SpoolError.updateUncertain(cardId: "card1", backup: "/b/card1.json", underlying: "timed out").description
            == "Updating playlist card1 may or may not have gone through (timed out). Check it in the Yoto app. A copy from before the change is at /b/card1.json.")
    }
}
