import Foundation
import Testing
@testable import SpoolKit

private func existingCard() throws -> JSONValue {
    let url = try #require(Bundle.module.url(forResource: "content_existing", withExtension: "json", subdirectory: "Fixtures"))
    let value = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    return try #require(value["card"])
}

private let newA = TranscodedTrack(title: "New A", sha256: "shaA", duration: 30, fileSize: 1000, channels: "stereo", format: "aac")
private let newB = TranscodedTrack(title: "New B", sha256: "shaB", duration: 40, fileSize: 2000, channels: "stereo", format: "aac")

private final class KeySequence: @unchecked Sendable {
    var keys: [String]
    init(_ keys: [String]) { self.keys = keys }
    func next() -> String { keys.removeFirst() }
}

private func chapters(_ card: JSONValue) -> [JSONValue] {
    card["content"]?["chapters"]?.arrayValue ?? []
}

@Suite struct PlaylistAppenderTests {
    @Test func preservesExistingChaptersAndUnknownFields() throws {
        let card = try existingCard()
        let out = PlaylistAppender.append([newA, newB], to: card, cardId: "card1")
        #expect(Array(chapters(out).prefix(3)) == chapters(card))
        #expect(out["content"]?["playbackType"]?.stringValue == "linear")
        #expect(out["content"]?["config"]?["resumeTimeout"]?.intValue == 2592000)
        #expect(out["metadata"]?["description"]?.stringValue == "test again")
        #expect(out["metadata"]?["creators"]?["status"]?.stringValue == "private")
        #expect(out["title"]?.stringValue == "MY test card")
    }

    @Test func appendsChaptersInOrder() throws {
        let out = PlaylistAppender.append([newA, newB], to: try existingCard(), cardId: "card1")
        #expect(PlaylistAppender.chapterTitles(out) == ["BabyElephantWalk60", "Fanfare60", "CantinaBand3", "New A", "New B"])
        let fourth = chapters(out)[3]
        let track = try #require(fourth["tracks"]?.arrayValue?.first)
        #expect(track["trackUrl"]?.stringValue == "yoto:#shaA")
        #expect(track["type"]?.stringValue == "audio")
        #expect(track["title"]?.stringValue == "New A")
        #expect(track["duration"]?.intValue == 30)
        #expect(track["fileSize"]?.intValue == 1000)
        #expect(track["channels"]?.stringValue == "stereo")
        #expect(track["format"]?.stringValue == "aac")
        #expect(track["display"]?["icon16x16"]?.stringValue == ContentBuilder.defaultIcon)
        #expect(fourth["display"]?["icon16x16"]?.stringValue == ContentBuilder.defaultIcon)
        #expect(track["overlayLabel"]?.stringValue == "4")
        #expect(fourth["overlayLabel"]?.stringValue == "4")
        #expect(chapters(out)[4]["overlayLabel"]?.stringValue == "5")
    }

    @Test func keysAreUniqueAgainstExisting() throws {
        let seq = KeySequence(["PmeUAfNAu", "PmeUAfNAu", "k1", "k1", "k2"])
        let out = PlaylistAppender.append([newA, newB], to: try existingCard(), cardId: "card1", makeKey: seq.next)
        #expect(Array(PlaylistAppender.chapterKeys(out).suffix(2)) == ["k1", "k2"])
        for chapter in chapters(out).suffix(2) {
            #expect(chapter["tracks"]?.arrayValue?.first?["key"] == chapter["key"])
        }
    }

    @Test func randomKeysLookLikeYotoKeys() {
        let key = PlaylistAppender.randomKey()
        #expect(key.count == 9)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        #expect(key.allSatisfy { allowed.contains($0) })
    }

    @Test func recomputesTotals() throws {
        let out = PlaylistAppender.append([newA, newB], to: try existingCard(), cardId: "card1")
        #expect(out["metadata"]?["media"]?["duration"]?.intValue == 123 + 70)
        #expect(out["metadata"]?["media"]?["fileSize"]?.intValue == 510751 + 3000)
        #expect(out["metadata"]?["media"]?["readableFileSize"] == nil)
    }

    @Test func updatesReadableFileSizeWhenPresent() throws {
        var card = try existingCard()
        card["metadata"]?["media"]?["readableFileSize"] = .double(0.5)
        let out = PlaylistAppender.append([newA], to: card, cardId: "card1")
        #expect(out["metadata"]?["media"]?["readableFileSize"] == .double(0.5))  // 511751 bytes → 0.5 MB
    }

    @Test func stripsServerFieldsAndSetsCardId() throws {
        var card = try existingCard()
        card["cardId"] = nil
        let out = PlaylistAppender.append([newA], to: card, cardId: "card1")
        for key in ["createdAt", "updatedAt", "userId", "deleted"] { #expect(out[key] == nil) }
        #expect(out["cardId"]?.stringValue == "card1")
    }

    @Test func appendsToEmptyPlaylist() {
        let out = PlaylistAppender.append([newA, newB], to: .object(["title": .string("X")]), cardId: "c")
        #expect(chapters(out).count == 2)
        #expect(chapters(out).map { $0["overlayLabel"]?.stringValue } == ["1", "2"])
        #expect(out["metadata"]?["media"]?["duration"]?.intValue == 70)
        #expect(out["title"]?.stringValue == "X")
    }

    @Test func missingTrackSizesCountAsZero() {
        let card = JSONValue.object(["content": .object(["chapters": .array([
            .object(["key": .string("a"), "title": .string("Old"), "tracks": .array([.object(["key": .string("a")])])]),
        ])])])
        let out = PlaylistAppender.append([newA], to: card, cardId: "c")
        #expect(out["metadata"]?["media"]?["duration"]?.intValue == 30)
        #expect(out["metadata"]?["media"]?["fileSize"]?.intValue == 1000)
    }

    @Test func normalizedIgnoresCaseAndWhitespace() {
        #expect(PlaylistAppender.normalized("  Fanfare60 ") == PlaylistAppender.normalized("fanfare60"))
    }
}
