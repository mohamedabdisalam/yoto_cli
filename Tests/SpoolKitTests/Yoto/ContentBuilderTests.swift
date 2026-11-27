import Foundation
import Testing
@testable import SpoolKit

private func track(_ title: String, sha: String = "abc", duration: Int = 60, size: Int = 1000,
                   channels: String = "stereo") -> TranscodedTrack {
    TranscodedTrack(title: title, sha256: sha, duration: duration, fileSize: size, channels: channels, format: "aac")
}

private func encode(_ r: ContentRequest) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try e.encode(r)
}

private func object(_ data: Data) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
}

@Suite struct ContentBuilderTests {
    @Test func twoTracksMatchFixture() throws {
        let req = ContentBuilder.make(
            title: "Bedtime Stories",
            tracks: [
                track("First", sha: "abc", duration: 60, size: 1_048_576, channels: "stereo"),
                TranscodedTrack(title: "Second", sha256: "def", duration: 90, fileSize: 524_288, channels: "mono", format: "aac"),
            ],
            coverURL: URL(string: "https://example.com/cover.jpg"))
        let url = try #require(Bundle.module.url(forResource: "content_two_tracks", withExtension: "json", subdirectory: "Fixtures"))
        let expected = try object(Data(contentsOf: url))
        #expect(try object(encode(req)) == expected)
    }

    @Test func oneChapterPerTrack() throws {
        let req = ContentBuilder.make(title: "T", tracks: (1...12).map { track("t\($0)") }, coverURL: nil)
        let chapters = req.content.chapters
        #expect(chapters.count == 12)
        for (i, c) in chapters.enumerated() {
            #expect(c.key == String(format: "%02d", i + 1))
            #expect(c.overlayLabel == "\(i + 1)")
            #expect(c.tracks.count == 1)
            #expect(c.tracks[0].key == c.key)
        }
    }

    @Test func trackUrlUsesSha() {
        let req = ContentBuilder.make(title: "T", tracks: [track("a")], coverURL: nil)
        #expect(req.content.chapters[0].tracks[0].trackUrl == "yoto:#abc")
    }

    @Test func metadataSums() {
        let req = ContentBuilder.make(title: "T", tracks: [
            track("a", duration: 60, size: 1_048_576), track("b", duration: 90, size: 524_288),
        ], coverURL: nil)
        #expect(req.metadata.media.duration == 150)
        #expect(req.metadata.media.fileSize == 1_572_864)
        #expect(req.metadata.media.readableFileSize == 1.5)
    }

    @Test func coverOmittedWhenNil() throws {
        let req = ContentBuilder.make(title: "T", tracks: [track("a")], coverURL: nil)
        let meta = try #require(try object(encode(req))["metadata"] as? NSDictionary)
        #expect(meta["cover"] == nil)
    }

    @Test func transcodedInfoAcceptsNumericChannelsAndFloats() throws {
        let json = #"{"duration": 12.6, "fileSize": 100.0, "channels": 2, "format": "aac"}"#
        let info = try JSONDecoder().decode(TranscodedInfo.self, from: Data(json.utf8))
        #expect(info == TranscodedInfo(duration: 13, fileSize: 100, channels: "2", format: "aac"))
        let s = try JSONDecoder().decode(TranscodedInfo.self, from: Data(#"{"duration":1,"fileSize":2,"channels":"stereo","format":"aac"}"#.utf8))
        #expect(s.channels == "stereo")
        let t = TranscodedTrack(title: "x", sha256: "h", info: info)
        #expect(t.sha256 == "h" && t.channels == "2" && t.duration == 13)
    }
}
