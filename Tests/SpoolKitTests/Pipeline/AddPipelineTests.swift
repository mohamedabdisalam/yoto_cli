import Foundation
import Testing
@testable import SpoolKit

private struct StubTokens: AccessTokenProvider {
    func validAccessToken() async throws -> String { "t" }
}

private let url1 = "https://www.youtube.com/watch?v=aaa"
private let url2 = "https://www.youtube.com/watch?v=bbb"
private let thumb1 = URL(string: "https://i.ytimg.com/vi/aaa/maxresdefault.jpg")!
private let thumb2 = URL(string: "https://i.ytimg.com/vi/bbb/maxresdefault.jpg")!
private let audio1 = Data("audio-aaa".utf8)
private let audio2 = Data("audio-bbb".utf8)

private let video1 = VideoInfo(url: url1, id: "aaa", title: "First", durationSeconds: 60, thumbnailURL: thumb1)
private let video2 = VideoInfo(url: url2, id: "bbb", title: "Second", durationSeconds: 90, thumbnailURL: thumb2)

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

private func infoJSON(_ v: VideoInfo) -> String {
    let thumb = v.thumbnailURL.map { #""\#($0.absoluteString)""# } ?? "null"
    return #"{"id": "\#(v.id)", "title": "\#(v.title)", "duration": \#(v.durationSeconds).0, "thumbnail": \#(thumb)}"#
}

private func uploadURLJSON(_ id: String) -> String {
    #"{"upload": {"uploadId": "\#(id)", "uploadUrl": "https://upload.example.com/\#(id)"}}"#
}

private func transcodedJSON(_ sha: String, duration: Int, size: Int) -> String {
    #"{"transcode": {"transcodedSha256": "\#(sha)", "transcodedInfo": {"duration": \#(duration), "fileSize": \#(size), "channels": "stereo", "format": "aac"}}}"#
}

private func isInfo(_ url: String) -> @Sendable ([String]) -> Bool {
    { $0.first == "--dump-single-json" && $0.last == url }
}

private func isDownload(_ url: String) -> @Sendable ([String]) -> Bool {
    { $0.contains("-x") && $0.last == url }
}

/// The `-o` template from a yt-dlp download call, resolved for `id`.
private func outputFile(_ args: [String], id: String) -> URL {
    let template = args[args.firstIndex(of: "-o")! + 1]
    return URL(fileURLWithPath: template.replacingOccurrences(of: "%(id)s.%(ext)s", with: "\(id).m4a"))
}

/// Stubs yt-dlp info for `info`, and a download that writes `audio` where yt-dlp would.
private func stubVideo(_ runner: FakeProcessRunner, _ info: VideoInfo, audio: Data) {
    runner.stub("yt-dlp", matching: isInfo(info.url), result: ProcessResult(exitCode: 0, stdout: Data(infoJSON(info).utf8)))
    runner.stub("yt-dlp", matching: isDownload(info.url)) { args in
        try audio.write(to: outputFile(args, id: info.id))
        return ProcessResult(exitCode: 0)
    }
}

private struct Harness {
    let runner = FakeProcessRunner()
    let http = FakeHTTPClient()
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("spool-pipeline-\(UUID().uuidString)", isDirectory: true)

    var pipeline: AddPipeline {
        AddPipeline(
            downloader: YouTubeDownloader(runner: runner),
            yoto: YotoClient(http: http, tokens: StubTokens(), sleep: { _ in }),
            http: http,
            tempRoot: tempRoot,
            backupRoot: backupRoot)
    }

    var backupRoot: URL { tempRoot.appendingPathComponent("backups", isDirectory: true) }

    /// Entries left under the temp root after a run.
    var leftovers: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: tempRoot.path)) ?? []
    }

    var downloadDirs: [URL] {
        runner.calls.filter { $0.arguments.contains("-x") }.map {
            outputFile($0.arguments, id: "x").deletingLastPathComponent()
        }
    }

    func yotoRequests(_ method: String, _ pathPrefix: String) -> [HTTPRequest] {
        http.requests.filter {
            $0.method == method && $0.url.host == "api.yotoplay.com" && $0.url.path.hasPrefix(pathPrefix)
        }
    }

    func cleanUp() { try? FileManager.default.removeItem(at: tempRoot) }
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

private func sentContent(_ h: Harness) throws -> [String: Any] {
    let request = try #require(h.yotoRequests("POST", "/content").first)
    let data = try #require(request.body)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func chapters(_ body: [String: Any]) -> [[String: Any]] {
    ((body["content"] as? [String: Any])?["chapters"] as? [[String: Any]]) ?? []
}

/// Signals once the gated call has started, so a test knows where the run is suspended.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiter: CheckedContinuation<Void, Never>?
    private var opened = false

    func open() {
        let w: CheckedContinuation<Void, Never>? = lock.withLock {
            opened = true
            defer { waiter = nil }
            return waiter
        }
        w?.resume()
    }

    func wait() async {
        await withCheckedContinuation { c in
            let resumeNow = lock.withLock {
                if opened { return true }
                waiter = c
                return false
            }
            if resumeNow { c.resume() }
        }
    }
}

@Suite struct AddPipelineTests {
    @Test func happyPathTwoVideos() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        stubVideo(h.runner, video2, audio: audio2)
        h.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: try fixture("transcode_pending"))
        h.http.enqueue(status: 200, json: transcodedJSON("sha-1", duration: 60, size: 1000))
        h.http.enqueue(status: 200, json: uploadURLJSON("up-2"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: transcodedJSON("sha-2", duration: 90, size: 2000))
        h.http.enqueue(status: 200, body: Data([0xFF, 0xD8]), headers: ["Content-Type": "image/jpeg"])
        h.http.enqueue(status: 200, json: try fixture("cover_upload"))
        h.http.enqueue(status: 200, json: try fixture("content_created"))

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1, url2], title: "  Bedtime  ", dryRun: false))

        #expect(error == nil)
        #expect(events == [
            .resolving(url: url1), .resolved(video1),
            .resolving(url: url2), .resolved(video2),
            .downloading(title: "First"), .uploading(title: "First"), .transcoding(title: "First"),
            .downloading(title: "Second"), .uploading(title: "Second"), .transcoding(title: "Second"),
            .uploadingCover,
            .creating(title: "Bedtime"),
            .created(cardId: "31yYU"),
        ])

        // Requests in order: per-video upload + transcode, then cover, then create.
        #expect(h.http.requests.map { "\($0.method) \($0.url.absoluteString)" } == [
            "GET https://api.yotoplay.com/media/transcode/audio/uploadUrl",
            "PUT https://upload.example.com/up-1",
            "GET https://api.yotoplay.com/media/upload/up-1/transcoded?loudnorm=false",
            "GET https://api.yotoplay.com/media/upload/up-1/transcoded?loudnorm=false",
            "GET https://api.yotoplay.com/media/transcode/audio/uploadUrl",
            "PUT https://upload.example.com/up-2",
            "GET https://api.yotoplay.com/media/upload/up-2/transcoded?loudnorm=false",
            "GET \(thumb1.absoluteString)",
            "POST https://api.yotoplay.com/media/coverImage/user/me/upload?autoconvert=true&coverType=default",
            "POST https://api.yotoplay.com/content",
        ])
        let puts = h.http.requests.filter { $0.method == "PUT" }
        #expect(puts.map(\.body) == [audio1, audio2])
        #expect(puts.map { $0.headers["Content-Type"] } == ["audio/mp4", "audio/mp4"])
        let coverRequest = try #require(h.yotoRequests("POST", "/media/coverImage").first)
        #expect(coverRequest.body == Data([0xFF, 0xD8]))
        #expect(coverRequest.headers["Content-Type"] == "image/jpeg")

        // Downloads ran sequentially, interleaved with uploads, in one run dir under tempRoot.
        #expect(h.runner.calls.map { $0.arguments.last! } == [url1, url2, url1, url2])
        let dirs = h.downloadDirs
        #expect(dirs.count == 2)
        #expect(Set(dirs.map(\.standardizedFileURL)).count == 1)
        #expect(dirs.first?.deletingLastPathComponent().standardizedFileURL == h.tempRoot.standardizedFileURL)

        let body = try sentContent(h)
        #expect(body["title"] as? String == "Bedtime")
        let sent = chapters(body)
        #expect(sent.count == 2)
        #expect(sent.map { $0["title"] as? String } == ["First", "Second"])
        let trackURLs = sent.map { (($0["tracks"] as? [[String: Any]])?.first?["trackUrl"] as? String) }
        #expect(trackURLs == ["yoto:#sha-1", "yoto:#sha-2"])
        let cover = (body["metadata"] as? [String: Any])?["cover"] as? [String: Any]
        #expect(cover?["imageL"] as? String == "https://cdn.example.com/cover.jpg")

        #expect(h.leftovers.isEmpty)
        for dir in dirs { #expect(!FileManager.default.fileExists(atPath: dir.path)) }
    }

    @Test func newTargetUnchanged() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        var noThumb = video1
        noThumb.thumbnailURL = nil
        stubVideo(h.runner, noThumb, audio: audio1)
        h.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: transcodedJSON("sha-1", duration: 60, size: 1000))
        h.http.enqueue(status: 200, json: try fixture("content_created"))

        let options = AddOptions(urls: [url1], target: .new(title: "Bedtime"), dryRun: false)
        #expect(options.title == "Bedtime")
        let (events, error) = await run(h.pipeline, options)

        #expect(error == nil)
        #expect(events == [
            .resolving(url: url1), .resolved(noThumb),
            .downloading(title: "First"), .uploading(title: "First"), .transcoding(title: "First"),
            .creating(title: "Bedtime"),
            .created(cardId: "31yYU"),
        ])
        let body = try sentContent(h)
        #expect(body["title"] as? String == "Bedtime")
        #expect(chapters(body).map { $0["title"] as? String } == ["First"])
    }

    @Test func existingUploadSkipsPut() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        var noThumb = video1
        noThumb.thumbnailURL = nil
        stubVideo(h.runner, noThumb, audio: audio1)
        h.http.enqueue(status: 200, json: try fixture("upload_url_null"))
        h.http.enqueue(status: 200, json: try fixture("transcode_done"))
        h.http.enqueue(status: 200, json: try fixture("content_created"))

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1], title: "Solo", dryRun: false))

        #expect(error == nil)
        #expect(events == [
            .resolving(url: url1), .resolved(noThumb),
            .downloading(title: "First"), .uploading(title: "First"), .transcoding(title: "First"),
            .creating(title: "Solo"), .created(cardId: "31yYU"),
        ])
        #expect(h.http.requests.filter { $0.method == "PUT" }.isEmpty)
        #expect(h.yotoRequests("GET", "/media/upload/up-123/transcoded").count == 1)
        let body = try sentContent(h)
        #expect(chapters(body).count == 1)
        #expect((body["metadata"] as? [String: Any])?["cover"] == nil)
        #expect(h.leftovers.isEmpty)
    }

    @Test func duplicateURLsDeduped() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        stubVideo(h.runner, video2, audio: audio2)
        h.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: transcodedJSON("sha-1", duration: 60, size: 1000))
        h.http.enqueue(status: 200, json: uploadURLJSON("up-2"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: transcodedJSON("sha-2", duration: 90, size: 2000))
        h.http.enqueue(status: 404) // thumbnail: no cover
        h.http.enqueue(status: 200, json: try fixture("content_created"))

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url2, url1, url2, url1], title: "Mix", dryRun: false))

        #expect(error == nil)
        #expect(events.prefix(4) == [.resolving(url: url2), .resolved(video2), .resolving(url: url1), .resolved(video1)])
        #expect(!events.contains(.uploadingCover))
        #expect(h.runner.calls.map { $0.arguments.last! } == [url2, url1, url2, url1])
        #expect(chapters(try sentContent(h)).map { $0["title"] as? String } == ["Second", "First"])
    }

    @Test func secondVideoUnavailableCreatesNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        h.runner.stub("yt-dlp", matching: isInfo(url2), result: ProcessResult(
            exitCode: 1, stderr: Data("ERROR: [youtube] bbb: Video unavailable\n".utf8)))

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1, url2], title: "T", dryRun: false))

        #expect(error as? SpoolError == .videoUnavailable(url: url2, reason: "ERROR: [youtube] bbb: Video unavailable"))
        #expect(events == [.resolving(url: url1), .resolved(video1), .resolving(url: url2)])
        #expect(h.http.requests.isEmpty)
        #expect(h.downloadDirs.isEmpty)
        #expect(h.leftovers.isEmpty)
    }

    @Test func overCapFailsBeforeUpload() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let long = VideoInfo(url: url2, id: "bbb", title: "Long", durationSeconds: 120 * 60)
        stubVideo(h.runner, video1, audio: audio1)
        stubVideo(h.runner, long, audio: audio2)

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1, url2], title: "T", dryRun: false))

        #expect(error as? SpoolError == .overDurationCap(url: url2, minutes: 90))
        #expect(events == [.resolving(url: url1), .resolved(video1), .resolving(url: url2), .resolved(long)])
        #expect(h.http.requests.isEmpty)
        #expect(h.downloadDirs.isEmpty)
        #expect(h.leftovers.isEmpty)
    }

    @Test func maxMinutesRaisesCap() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let long = VideoInfo(url: url1, id: "aaa", title: "Long", durationSeconds: 120 * 60)
        stubVideo(h.runner, long, audio: audio1)

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1], title: "T", dryRun: true, maxMinutes: 120))

        #expect(error == nil)
        #expect(events.last == .dryRunPlan(title: "T", videos: [long]))
    }

    @Test func transcodeTimeoutCreatesNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        h.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h.http.enqueue(status: 200)
        let polls = PollSchedule.forDuration(seconds: video1.durationSeconds).delays.count + 1
        for _ in 0..<polls { h.http.enqueue(status: 200, json: try fixture("transcode_pending")) }

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1], title: "T", dryRun: false))

        #expect(error as? SpoolError == .transcodeTimeout(title: "First", seconds: 120))
        #expect(events.last == .transcoding(title: "First"))
        #expect(h.yotoRequests("GET", "/media/upload/up-1/transcoded").count == polls)
        #expect(h.yotoRequests("POST", "/content").isEmpty)
        #expect(h.downloadDirs.count == 1)
        #expect(h.leftovers.isEmpty)
    }

    @Test func dryRunMakesNoYotoCalls() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        stubVideo(h.runner, video2, audio: audio2)

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1, url2], title: " Plan ", dryRun: true))

        #expect(error == nil)
        #expect(events == [
            .resolving(url: url1), .resolved(video1),
            .resolving(url: url2), .resolved(video2),
            .dryRunPlan(title: "Plan", videos: [video1, video2]),
        ])
        #expect(h.http.requests.isEmpty)
        #expect(h.downloadDirs.isEmpty)
        #expect(h.leftovers.isEmpty)
    }

    @Test func dryRunStillReportsCapViolations() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let long = VideoInfo(url: url1, id: "aaa", title: "Long", durationSeconds: 91 * 60)
        stubVideo(h.runner, long, audio: audio1)

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1], title: "T", dryRun: true))

        #expect(error as? SpoolError == .overDurationCap(url: url1, minutes: 90))
        #expect(!events.contains { if case .dryRunPlan = $0 { true } else { false } })
    }

    @Test func putFailureOnSecondVideoNamesStepAndVideo() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        stubVideo(h.runner, video2, audio: audio2)
        h.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: transcodedJSON("sha-1", duration: 60, size: 1000))
        h.http.enqueue(status: 200, json: uploadURLJSON("up-2"))
        h.http.enqueue(status: 500, body: Data("<Error>InternalError</Error>".utf8))

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1, url2], title: "Bedtime", dryRun: false))

        let expected = SpoolError.stepFailed(step: "Uploading", title: "Second",
                                             underlying: "HTTP 500: <Error>InternalError</Error>")
        #expect(error as? SpoolError == expected)
        #expect(expected.description == #"Uploading "Second" failed: HTTP 500: <Error>InternalError</Error>"#)
        #expect(events.last == .uploading(title: "Second"))
        #expect(h.http.requests.filter { $0.method == "PUT" }.count == 2)
        #expect(h.yotoRequests("POST", "/content").isEmpty)
        #expect(h.leftovers.isEmpty)
    }

    @Test func otherStepFailuresNameStepAndVideo() async throws {
        // Download failure that is not already a named SpoolError.
        let h = Harness()
        defer { h.cleanUp() }
        h.runner.stub("yt-dlp", matching: isInfo(url1),
                      result: ProcessResult(exitCode: 0, stdout: Data(infoJSON(video1).utf8)))
        h.runner.stub("yt-dlp", matching: isDownload(url1), throwing: SpoolError.toolMissing("yt-dlp"))
        let (_, downloadError) = await run(h.pipeline, AddOptions(urls: [url1], title: "T", dryRun: false))
        #expect(downloadError as? SpoolError == .stepFailed(
            step: "Downloading", title: "First", underlying: SpoolError.toolMissing("yt-dlp").description))

        // Upload URL request failure.
        let h2 = Harness()
        defer { h2.cleanUp() }
        stubVideo(h2.runner, video1, audio: audio1)
        h2.http.enqueue(status: 401, json: #"{"error": {"code": "UNAUTHORIZED", "message": "Bad token"}}"#)
        let (_, uploadError) = await run(h2.pipeline, AddOptions(urls: [url1], title: "T", dryRun: false))
        #expect(uploadError as? SpoolError == .stepFailed(step: "Uploading", title: "First", underlying: "HTTP 401: Bad token"))

        // Transcode poll failure.
        let h3 = Harness()
        defer { h3.cleanUp() }
        stubVideo(h3.runner, video1, audio: audio1)
        h3.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h3.http.enqueue(status: 200)
        h3.http.enqueue(status: 503, body: Data("busy".utf8))
        let (_, transcodeError) = await run(h3.pipeline, AddOptions(urls: [url1], title: "T", dryRun: false))
        #expect(transcodeError as? SpoolError == .stepFailed(step: "Transcoding", title: "First", underlying: "HTTP 503: busy"))
    }

    @Test func createFailureNamesPlaylist() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        var noThumb = video1
        noThumb.thumbnailURL = nil
        stubVideo(h.runner, noThumb, audio: audio1)
        h.http.enqueue(status: 200, json: try fixture("upload_url_null"))
        h.http.enqueue(status: 200, json: try fixture("transcode_done"))
        h.http.enqueue(status: 400, json: #"{"error": {"code": "BAD", "message": "Invalid content"}}"#)

        let (_, error) = await run(h.pipeline, AddOptions(urls: [url1], title: " Bedtime ", dryRun: false))

        let expected = SpoolError.stepFailed(step: "Creating playlist", title: "Bedtime", underlying: "HTTP 400: Invalid content")
        #expect(error as? SpoolError == expected)
        #expect(expected.description == #"Creating playlist "Bedtime" failed: HTTP 400: Invalid content"#)
    }

    @Test func dryRunNeverBuildsYotoClient() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        let pipeline = AddPipeline(downloader: YouTubeDownloader(runner: h.runner), http: h.http,
                                   tempRoot: h.tempRoot, backupRoot: h.backupRoot,
                                   yoto: { throw SpoolError.missingClientID })

        let (events, error) = await run(pipeline, AddOptions(urls: [url1], title: "T", dryRun: true))
        #expect(error == nil)
        #expect(events.last == .dryRunPlan(title: "T", videos: [video1]))

        // A real run fails fast, before resolving any video.
        let (realEvents, realError) = await run(pipeline, AddOptions(urls: [url1], title: "T", dryRun: false))
        #expect(realError as? SpoolError == .missingClientID)
        #expect(realEvents.isEmpty)
        #expect(h.runner.calls.count == 1)
    }

    @Test func coverFailureIsNonFatal() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        stubVideo(h.runner, video1, audio: audio1)
        h.http.enqueue(status: 200, json: uploadURLJSON("up-1"))
        h.http.enqueue(status: 200)
        h.http.enqueue(status: 200, json: transcodedJSON("sha-1", duration: 60, size: 1000))
        h.http.enqueue(status: 200, body: Data([1]), headers: ["Content-Type": "image/jpeg"])
        h.http.enqueue(status: 500, json: "boom") // cover upload fails
        h.http.enqueue(status: 200, json: try fixture("content_created"))

        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1], title: "T", dryRun: false))

        #expect(error == nil)
        #expect(events.suffix(3) == [.uploadingCover, .creating(title: "T"), .created(cardId: "31yYU")])
        let body = try sentContent(h)
        #expect((body["metadata"] as? [String: Any])?["cover"] == nil)
        #expect(h.leftovers.isEmpty)
    }

    @Test func blankTitleRejected() async throws {
        let h = Harness()
        let (events, error) = await run(h.pipeline, AddOptions(urls: [url1], title: "  \n ", dryRun: false))
        #expect(error as? SpoolError == .emptyTitle)
        #expect(events.isEmpty)
        #expect(h.runner.calls.isEmpty)
        #expect(SpoolError.emptyTitle.description == "Playlist title can't be empty.")
    }

    @Test func noURLsRejected() async throws {
        let h = Harness()
        let (events, error) = await run(h.pipeline, AddOptions(urls: [], title: "T", dryRun: false))
        #expect(error as? SpoolError == .noURLs)
        #expect(events.isEmpty)
        #expect(h.runner.calls.isEmpty)
        #expect(SpoolError.noURLs.description == "Give at least one YouTube URL.")
    }

    @Test func cancellationMidRunCleansUp() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let entered = Gate()
        h.runner.stub("yt-dlp", matching: isInfo(url1),
                      result: ProcessResult(exitCode: 0, stdout: Data(infoJSON(video1).utf8)))
        h.runner.stub("yt-dlp", matching: isDownload(url1)) { args in
            try audio1.write(to: outputFile(args, id: video1.id))
            entered.open()
            try await Task.sleep(for: .seconds(60)) // suspended here until cancelled
            return ProcessResult(exitCode: 0)
        }

        let pipeline = h.pipeline
        let consumer = Task {
            var events: [PipelineEvent] = []
            for try await event in pipeline.run(AddOptions(urls: [url1], title: "T", dryRun: false)) {
                events.append(event)
            }
            return events
        }
        await entered.wait()
        let runDir = try #require(h.downloadDirs.first)
        #expect(FileManager.default.fileExists(atPath: runDir.path))

        consumer.cancel()
        _ = try? await consumer.value

        // The work task unwinds asynchronously after the consumer goes away.
        for _ in 0..<500 where FileManager.default.fileExists(atPath: runDir.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: runDir.path))
        #expect(h.leftovers.isEmpty)
        #expect(h.http.requests.isEmpty)
        #expect(h.yotoRequests("POST", "/content").isEmpty)
    }
}
