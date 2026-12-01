import Foundation
import Testing
@testable import SpoolKit

private struct StubTokens: AccessTokenProvider {
    func validAccessToken() async throws -> String { "t" }
}

private struct SignedOutTokens: AccessTokenProvider {
    func validAccessToken() async throws -> String { throw SpoolError.notSignedIn }
}

private func url(_ id: String) -> String { "https://www.youtube.com/watch?v=\(id)" }
private func video(_ id: String, _ title: String, _ seconds: Int = 60) -> VideoInfo {
    VideoInfo(url: url(id), id: id, title: title, durationSeconds: seconds, thumbnailURL: nil)
}

private let mineJSON = #"{"cards":[{"cardId":"card1","title":"MY test card"},{"cardId":"other","title":"Other"}]}"#

private func existingJSON() throws -> String {
    let u = try #require(Bundle.module.url(forResource: "content_existing", withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: u, encoding: .utf8)
}

private func existingCard() throws -> JSONValue {
    try #require(try JSONDecoder().decode(JSONValue.self, from: Data(existingJSON().utf8))["card"])
}

private func json(_ value: JSONValue) -> String {
    String(decoding: try! JSONEncoder().encode(["card": value]), as: UTF8.self)
}

private func uploadURLJSON(_ id: String) -> String {
    #"{"upload": {"uploadId": "\#(id)", "uploadUrl": "https://upload.example.com/\#(id)"}}"#
}

private func transcodedJSON(_ sha: String) -> String {
    #"{"transcode": {"transcodedSha256": "\#(sha)", "transcodedInfo": {"duration": 60, "fileSize": 1000, "channels": "stereo", "format": "aac"}}}"#
}

private func stubVideo(_ runner: FakeProcessRunner, _ v: VideoInfo, downloadFails: Bool = false) {
    let info = #"{"id": "\#(v.id)", "title": "\#(v.title)", "duration": \#(v.durationSeconds).0, "thumbnail": null}"#
    runner.stub("yt-dlp", matching: { $0.first == "--dump-single-json" && $0.last == v.url },
                result: ProcessResult(exitCode: 0, stdout: Data(info.utf8)))
    runner.stub("yt-dlp", matching: { $0.contains("-x") && $0.last == v.url }) { args in
        if downloadFails { return ProcessResult(exitCode: 1, stderr: Data("ERROR: boom".utf8)) }
        let template = args[args.firstIndex(of: "-o")! + 1]
        let file = URL(fileURLWithPath: template.replacingOccurrences(of: "%(id)s.%(ext)s", with: "\(v.id).m4a"))
        try Data("audio-\(v.id)".utf8).write(to: file)
        return ProcessResult(exitCode: 0)
    }
}

/// Upload URL, PUT, one finished transcode poll.
private func enqueueUpload(_ http: FakeHTTPClient, _ id: String) {
    http.enqueue(status: 200, json: uploadURLJSON(id))
    http.enqueue(status: 200)
    http.enqueue(status: 200, json: transcodedJSON("sha-\(id)"))
}

/// Answers a GET with the body of the most recent POST /content, as Yoto would after saving.
private func enqueueEchoOfLastPost(_ http: FakeHTTPClient) {
    http.enqueue { requests in
        let post = requests.last { $0.method == "POST" && $0.url.path == "/content" }
        let card = post.flatMap { $0.body }.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } ?? .null
        return HTTPResponse(status: 200, headers: [:], body: Data(json(card).utf8))
    }
}

private struct Harness {
    let runner = FakeProcessRunner()
    let http = FakeHTTPClient()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("spool-append-\(UUID().uuidString)", isDirectory: true)
    var tempRoot: URL { root.appendingPathComponent("tmp", isDirectory: true) }
    var backupRoot: URL { root.appendingPathComponent("backups", isDirectory: true) }

    func pipeline(tokens: AccessTokenProvider = StubTokens()) -> AddPipeline {
        AddPipeline(downloader: YouTubeDownloader(runner: runner),
                    yoto: YotoClient(http: http, tokens: tokens, sleep: { _ in }),
                    http: http, tempRoot: tempRoot, backupRoot: backupRoot)
    }

    var backups: [String] { (try? FileManager.default.contentsOfDirectory(atPath: backupRoot.path)) ?? [] }
    var leftovers: [String] { (try? FileManager.default.contentsOfDirectory(atPath: tempRoot.path)) ?? [] }
    var posts: [HTTPRequest] { http.requests.filter { $0.method == "POST" && $0.url.path == "/content" } }
    var uploads: [HTTPRequest] { http.requests.filter { $0.url.path.hasSuffix("/uploadUrl") } }

    func postedChapterTitles() throws -> [String] {
        let body = try #require(posts.first?.body)
        return PlaylistAppender.chapterTitles(try JSONDecoder().decode(JSONValue.self, from: body))
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

private func run(_ pipeline: AddPipeline, _ options: AddOptions) async -> (events: [PipelineEvent], error: (any Error)?) {
    var events: [PipelineEvent] = []
    do {
        for try await event in pipeline.run(options) { events.append(event) }
        return (events, nil)
    } catch {
        return (events, error)
    }
}

private func toCard(_ urls: [String], dryRun: Bool = false) -> AddOptions {
    AddOptions(urls: urls, target: .existing(query: "MY test card"), dryRun: dryRun)
}

@Suite struct AddPipelineAppendTests {
    @Test func appendsAndVerifies() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("new1", "New Song")
        stubVideo(h.runner, v)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "new1")
        h.http.enqueue(status: 200, json: try existingJSON())
        h.http.enqueue(status: 200, json: #"{"card":{"cardId":"card1"}}"#)
        enqueueEchoOfLastPost(h.http)

        let (events, error) = await run(h.pipeline(), toCard([v.url]))

        #expect(error == nil)
        #expect(h.http.requests.map { "\($0.method) \($0.url.absoluteString)" } == [
            "GET https://api.yotoplay.com/content/mine",
            "GET https://api.yotoplay.com/content/card1",
            "GET https://api.yotoplay.com/media/transcode/audio/uploadUrl",
            "PUT https://upload.example.com/new1",
            "GET https://api.yotoplay.com/media/upload/new1/transcoded?loudnorm=false",
            "GET https://api.yotoplay.com/content/card1",
            "POST https://api.yotoplay.com/content",
            "GET https://api.yotoplay.com/content/card1",
        ])
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(h.posts.first?.body))
        let posted = body["content"]?["chapters"]?.arrayValue ?? []
        let original = try existingCard()["content"]?["chapters"]?.arrayValue ?? []
        #expect(posted.count == 4)
        #expect(Array(posted.prefix(3)) == original)
        #expect(body["cardId"]?.stringValue == "card1")
        #expect(events.first == .foundPlaylist(title: "MY test card", cardId: "card1", chapters: 3))
        #expect(events.contains(.updating(title: "MY test card")))
        #expect(events.last == .updated(cardId: "card1", added: 1, total: 4))
        #expect(!events.contains { if case .uploadingCover = $0 { return true } else { return false } })
        #expect(h.backups.count == 1)
        #expect(h.leftovers.isEmpty)
    }

    @Test func appendsToFreshCopy() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("new1", "New Song")
        stubVideo(h.runner, v)
        var fresh = try existingCard()
        var list = fresh["content"]?["chapters"]?.arrayValue ?? []
        list.append(.object(["key": .string("inApp1"), "title": .string("Added In App"), "tracks": .array([])]))
        fresh["content"]?["chapters"] = .array(list)

        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "new1")
        h.http.enqueue(status: 200, json: json(fresh))
        h.http.enqueue(status: 200, json: #"{"card":{"cardId":"card1"}}"#)
        enqueueEchoOfLastPost(h.http)

        let (events, error) = await run(h.pipeline(), toCard([v.url]))

        #expect(error == nil)
        #expect(try h.postedChapterTitles() == ["BabyElephantWalk60", "Fanfare60", "CantinaBand3", "Added In App", "New Song"])
        #expect(events.last == .updated(cardId: "card1", added: 1, total: 5))
    }

    @Test func skipsDuplicatesCaseInsensitively() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let dupExisting = video("d1", "fanfare60 ")
        let fresh = video("n1", "New")
        let dupInBatch = video("n2", "new")
        for v in [dupExisting, fresh, dupInBatch] { stubVideo(h.runner, v) }
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "n1")
        h.http.enqueue(status: 200, json: try existingJSON())
        h.http.enqueue(status: 200, json: #"{"card":{"cardId":"card1"}}"#)
        enqueueEchoOfLastPost(h.http)

        let (events, error) = await run(h.pipeline(), toCard([dupExisting.url, fresh.url, dupInBatch.url]))

        #expect(error == nil)
        #expect(events.contains(.skippedDuplicate(title: "fanfare60 ")))
        #expect(events.contains(.skippedDuplicate(title: "new")))
        #expect(h.uploads.count == 1)
        #expect(try h.postedChapterTitles().count == 4)
        #expect(!h.runner.calls.contains { $0.arguments.contains("-x") && $0.arguments.last != fresh.url })
    }

    @Test func allDuplicatesWritesNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("d1", "Fanfare60")
        stubVideo(h.runner, v)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())

        let (_, error) = await run(h.pipeline(), toCard([v.url]))

        #expect(error as? SpoolError == .nothingToAdd)
        #expect(h.uploads.isEmpty)
        #expect(h.posts.isEmpty)
        #expect(h.backups.isEmpty)
    }

    @Test func oneFailingVideoWritesNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let ok = video("ok1", "Good")
        let bad = video("bad1", "Bad")
        stubVideo(h.runner, ok)
        stubVideo(h.runner, bad, downloadFails: true)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "ok1")

        let (_, error) = await run(h.pipeline(), toCard([ok.url, bad.url]))

        #expect(error != nil)
        #expect(h.posts.isEmpty)
        #expect(h.backups.isEmpty)
        #expect(h.leftovers.isEmpty)
    }

    @Test func verifyMismatchFails() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("new1", "New Song")
        stubVideo(h.runner, v)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "new1")
        h.http.enqueue(status: 200, json: try existingJSON())
        h.http.enqueue(status: 200, json: #"{"card":{"cardId":"card1"}}"#)
        h.http.enqueue(status: 200, json: try existingJSON())  // Yoto "lost" the new chapter.

        let (events, error) = await run(h.pipeline(), toCard([v.url]))

        guard case .verifyFailed(let cardId, let backup) = error as? SpoolError else {
            Issue.record("expected verifyFailed, got \(String(describing: error))")
            return
        }
        #expect(cardId == "card1")
        #expect(FileManager.default.fileExists(atPath: backup))
        #expect(!events.contains { if case .updated = $0 { return true } else { return false } })
    }

    @Test func failedSaveReportsBackup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("new1", "New Song")
        stubVideo(h.runner, v)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "new1")
        h.http.enqueue(status: 200, json: try existingJSON())
        h.http.enqueue(status: 504, json: "{}")  // Yoto may or may not have saved it.

        let (_, error) = await run(h.pipeline(), toCard([v.url]))

        guard case .updateUncertain(let cardId, let backup, _) = error as? SpoolError else {
            Issue.record("expected updateUncertain, got \(String(describing: error))")
            return
        }
        #expect(cardId == "card1")
        #expect(FileManager.default.fileExists(atPath: backup))
    }

    @Test func failedCheckAfterSaveReportsBackup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("new1", "New Song")
        stubVideo(h.runner, v)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())
        enqueueUpload(h.http, "new1")
        h.http.enqueue(status: 200, json: try existingJSON())
        h.http.enqueue(status: 200, json: #"{"card":{"cardId":"card1"}}"#)
        h.http.enqueue(status: 500, json: "{}")

        let (_, error) = await run(h.pipeline(), toCard([v.url]))

        guard case .updateUncertain(_, let backup, _) = error as? SpoolError else {
            Issue.record("expected updateUncertain, got \(String(describing: error))")
            return
        }
        #expect(FileManager.default.fileExists(atPath: backup))
    }

    @Test func existingDryRunShowsPlan() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let v = video("new1", "New Song")
        stubVideo(h.runner, v)
        h.http.enqueue(status: 200, json: mineJSON)
        h.http.enqueue(status: 200, json: try existingJSON())

        let (events, error) = await run(h.pipeline(), toCard([v.url], dryRun: true))

        #expect(error == nil)
        #expect(events.last == .dryRunAppendPlan(
            title: "MY test card", existing: ["BabyElephantWalk60", "Fanfare60", "CantinaBand3"], adding: [v]))
        #expect(h.http.requests.count == 2)
        #expect(!h.runner.calls.contains { $0.arguments.contains("-x") })
        #expect(h.backups.isEmpty)
    }

    @Test func existingDryRunNeedsSignInBeforeYtDlp() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let noClient = AddPipeline(downloader: YouTubeDownloader(runner: h.runner), http: h.http,
                                   tempRoot: h.tempRoot, backupRoot: h.backupRoot,
                                   yoto: { throw SpoolError.notSignedIn })
        let (_, error) = await run(noClient, toCard([url("x")], dryRun: true))
        #expect(error as? SpoolError == .notSignedIn)
        #expect(h.runner.calls.isEmpty)

        let (_, error2) = await run(h.pipeline(tokens: SignedOutTokens()), toCard([url("x")], dryRun: true))
        #expect(error2 as? SpoolError == .notSignedIn)
        #expect(h.runner.calls.isEmpty)
    }

    @Test func notFoundStopsBeforeYtDlp() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.http.enqueue(status: 200, json: mineJSON)
        let options = AddOptions(urls: [url("x")], target: .existing(query: "Nope"), dryRun: false)
        let (_, error) = await run(h.pipeline(), options)
        #expect(error as? SpoolError == .playlistNotFound("Nope"))
        #expect(h.runner.calls.isEmpty)
    }
}
