import Foundation
import Testing
@testable import SpoolKit

private struct StubTokens: AccessTokenProvider {
    func validAccessToken() async throws -> String { "t" }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Duration] = []
    var calls: [Duration] { lock.withLock { recorded } }
    func record(_ d: Duration) { lock.withLock { recorded.append(d) } }
}

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

private func make(_ http: FakeHTTPClient, _ rec: SleepRecorder = SleepRecorder()) -> YotoClient {
    YotoClient(http: http, tokens: StubTokens(), sleep: { rec.record($0) })
}

private let bearer = "Bearer t"

@Suite struct YotoClientTests {
    @Test func requestUploadURL() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("upload_url"))
        let r = try await make(http).requestUploadURL()
        #expect(r.uploadId == "up-123")
        #expect(r.uploadURL == URL(string: "https://upload.example.com/put?sig=abc"))
        let req = http.requests[0]
        #expect(req.method == "GET")
        #expect(req.url.absoluteString == "https://api.yotoplay.com/media/transcode/audio/uploadUrl")
        #expect(req.headers["Authorization"] == bearer)
        #expect(req.headers["Accept"] == "application/json")
    }

    @Test func nullUploadURLDecodesToNil() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("upload_url_null"))
        let r = try await make(http).requestUploadURL()
        #expect(r.uploadURL == nil)
        #expect(r.uploadId == "up-123")
    }

    @Test func putAudioSendsBytesWithoutAuth() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("spool-\(UUID().uuidString).m4a")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let target = URL(string: "https://upload.example.com/put?sig=abc")!
        try await make(http).putAudio(file, to: target, contentType: "audio/mp4")
        let req = http.requests[0]
        #expect(req.method == "PUT")
        #expect(req.url == target)
        #expect(req.body == Data([1, 2, 3]))
        #expect(req.headers == ["Content-Type": "audio/mp4"])
        #expect(req.headers["Authorization"] == nil)
    }

    @Test func pollsUntilSha() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("transcode_pending"))
        http.enqueue(status: 200, json: #"{"transcode": {}}"#)
        http.enqueue(status: 200, json: try fixture("transcode_done"))
        let rec = SleepRecorder()
        let track = try await make(http, rec).waitForTranscode(
            uploadId: "up-123", title: "Song",
            schedule: PollSchedule(delays: [.milliseconds(1), .milliseconds(2), .milliseconds(3)]))
        #expect(track == TranscodedTrack(title: "Song", sha256: "sha-xyz", duration: 123, fileSize: 456, channels: "stereo", format: "aac"))
        #expect(rec.calls == [.milliseconds(1), .milliseconds(2)])
        #expect(http.requests.count == 3)
        let req = http.requests[0]
        #expect(req.method == "GET")
        #expect(req.url.absoluteString == "https://api.yotoplay.com/media/upload/up-123/transcoded?loudnorm=false")
        #expect(req.headers["Authorization"] == bearer)
    }

    @Test func pollTimesOut() async throws {
        let http = FakeHTTPClient()
        for _ in 0..<4 { http.enqueue(status: 200, json: try fixture("transcode_pending")) }
        let rec = SleepRecorder()
        let schedule = PollSchedule(delays: [.milliseconds(500), .milliseconds(750), .milliseconds(1250)])
        await #expect(throws: SpoolError.transcodeTimeout(title: "Song", seconds: 3)) {
            _ = try await make(http, rec).waitForTranscode(uploadId: "u", title: "Song", schedule: schedule)
        }
        #expect(rec.calls.count == 3)
    }

    @Test func uploadCover() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("cover_upload"))
        let url = try await make(http).uploadCover(imageData: Data([9, 8]), contentType: "image/png")
        #expect(url == URL(string: "https://cdn.example.com/cover.jpg"))
        let req = http.requests[0]
        #expect(req.method == "POST")
        #expect(req.url.absoluteString == "https://api.yotoplay.com/media/coverImage/user/me/upload?autoconvert=true&coverType=default")
        #expect(req.body == Data([9, 8]))
        #expect(req.headers["Content-Type"] == "image/png")
        #expect(req.headers["Authorization"] == bearer)
    }

    @Test func createContent() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("content_created"))
        let request = ContentBuilder.make(
            title: "Album",
            tracks: [TranscodedTrack(title: "A", sha256: "s", duration: 1, fileSize: 2, channels: "stereo", format: "aac")],
            coverURL: nil)
        let id = try await make(http).createContent(request)
        #expect(id == "31yYU")
        let req = http.requests[0]
        #expect(req.method == "POST")
        #expect(req.url.absoluteString == "https://api.yotoplay.com/content")
        #expect(req.headers["Content-Type"] == "application/json")
        #expect(req.headers["Authorization"] == bearer)
        let body = try #require(req.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["title"] as? String == "Album")
    }

    @Test func listMine() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("content_mine"))
        let cards = try await make(http).listMine()
        #expect(cards == [CardSummary(cardId: "31yYU", title: "Testing Podcast"), CardSummary(cardId: "abc12", title: "Other")])
        #expect(http.requests[0].method == "GET")
        #expect(http.requests[0].url.absoluteString == "https://api.yotoplay.com/content/mine")
        #expect(http.requests[0].headers["Authorization"] == bearer)
    }

    @Test func deleteContent() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("delete_ok"))
        try await make(http).deleteContent(cardId: "31yYU")
        #expect(http.requests[0].method == "DELETE")
        #expect(http.requests[0].url.absoluteString == "https://api.yotoplay.com/content/31yYU")
        #expect(http.requests[0].headers["Authorization"] == bearer)
    }

    @Test func delete404MapsToError() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 404, json: #"{"error":"not found"}"#)
        await #expect(throws: SpoolError.http(status: 404, body: "not found")) {
            try await make(http).deleteContent(cardId: "nope")
        }
    }

    @Test func http500MapsToError() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 500, json: "boom")
        await #expect(throws: SpoolError.http(status: 500, body: "boom")) {
            _ = try await make(http).listMine()
        }
    }

    @Test func malformedJSONPropagatesDecodingError() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: #"{"nope": 1}"#)
        await #expect(throws: DecodingError.self) {
            _ = try await make(http).listMine()
        }
    }

    @Test func responseHeaderLookupIsCaseInsensitive() {
        let r = HTTPResponse(status: 200, headers: ["Content-Type": "x/y"])
        #expect(r.header("content-type") == "x/y")
        #expect(r.header("CONTENT-TYPE") == "x/y")
        #expect(r.header("etag") == nil)
    }
}

@Suite struct YotoClientContentTests {
    @Test func getContentUnwrapsCard() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("content_existing"))
        let card = try await make(http).getContent(cardId: "card1")
        #expect(card["cardId"]?.stringValue == "card1")
        let req = http.requests[0]
        #expect(req.method == "GET")
        #expect(req.url.absoluteString == "https://api.yotoplay.com/content/card1")
        #expect(req.url.query == nil)
        #expect(req.headers["Authorization"] == bearer)
    }

    @Test func getContentAcceptsUnwrappedObject() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: #"{"cardId":"card1","title":"T"}"#)
        let card = try await make(http).getContent(cardId: "card1")
        #expect(card["title"]?.stringValue == "T")
    }

    @Test func getContentRejectsNonObject() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: "[]")
        await #expect(throws: SpoolError.badPlaylist(cardId: "card1")) {
            try await make(http).getContent(cardId: "card1")
        }
    }

    @Test func updateContentPostsWholeCard() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: #"{"card":{"cardId":"card1"}}"#)
        let card = JSONValue.object(["cardId": .string("card1"), "title": .string("T")])
        try await make(http).updateContent(card)
        #expect(http.requests.count == 1)
        let req = http.requests[0]
        #expect(req.method == "POST")
        #expect(req.url.absoluteString == "https://api.yotoplay.com/content")
        #expect(req.headers["Content-Type"] == "application/json")
        let body = try #require(req.body)
        #expect(try JSONDecoder().decode(JSONValue.self, from: body) == card)
    }
}
