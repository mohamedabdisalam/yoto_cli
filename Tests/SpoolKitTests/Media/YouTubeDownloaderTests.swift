import Foundation
import Testing
@testable import SpoolKit

private func fixtureData(_ name: String, _ ext: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private let watch = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
private let privateReason =
    "ERROR: [youtube] abc123: Private video. Sign in if you've been granted access to this video"

private func sample(id: String = "dQw4w9WgXcQ", seconds: Int = 213) -> VideoInfo {
    VideoInfo(url: watch, id: id, title: "T", durationSeconds: seconds,
              thumbnailURL: URL(string: "https://i.ytimg.com/x.jpg"))
}

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct YouTubeDownloaderTests {
    @Test func parsesInfoFixture() async throws {
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 0, stdout: try fixtureData("ytdlp_info", "json")))
        let info = try await YouTubeDownloader(runner: runner).info(for: watch)
        #expect(info == VideoInfo(
            url: watch, id: "dQw4w9WgXcQ", title: "Bedtime Story: The Sleepy Owl", durationSeconds: 213,
            thumbnailURL: URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg")))
        #expect(runner.calls.last?.arguments == ["--dump-single-json", "--no-playlist", "--no-warnings", "--", watch])
    }

    @Test func missingDurationIsUnavailable() async throws {
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 0, stdout: Data(#"{"id":"a","title":"Live"}"#.utf8)))
        await #expect(throws: SpoolError.videoUnavailable(url: watch, reason: "No duration (live stream?)")) {
            try await YouTubeDownloader(runner: runner).info(for: watch)
        }
    }

    @Test func privateVideoMapsToUnavailable() async throws {
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(
            exitCode: 1, stderr: try fixtureData("ytdlp_private_stderr", "txt")))
        await #expect(throws: SpoolError.videoUnavailable(url: watch, reason: privateReason)) {
            try await YouTubeDownloader(runner: runner).info(for: watch)
        }
    }

    @Test func reasonFallsBackToLastLineThenExitCode() async throws {
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 2, stderr: Data("oops\n\n".utf8)))
        await #expect(throws: SpoolError.videoUnavailable(url: watch, reason: "oops")) {
            try await YouTubeDownloader(runner: runner).info(for: watch)
        }
        let empty = FakeProcessRunner()
        empty.stub("yt-dlp", result: ProcessResult(exitCode: 3))
        await #expect(throws: SpoolError.videoUnavailable(url: watch, reason: "yt-dlp exited with code 3")) {
            try await YouTubeDownloader(runner: empty).info(for: watch)
        }
    }

    @Test func missingYtDlp() async throws {
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", throwing: SpoolError.toolMissing("yt-dlp"))
        await #expect(throws: SpoolError.toolMissing("yt-dlp")) {
            try await YouTubeDownloader(runner: runner).info(for: watch)
        }
    }

    @Test func downloadArgsExactAndReturnsM4a() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("dQw4w9WgXcQ.m4a")
        try Data([1]).write(to: file)
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 0))
        let out = try await YouTubeDownloader(runner: runner).downloadAudio(sample(), to: dir)
        #expect(out == file)
        #expect(runner.calls.last?.arguments == [
            "--no-playlist", "-f", "bestaudio", "-x", "--audio-format", "m4a",
            "-o", dir.path + "/%(id)s.%(ext)s", "--", watch,
        ])
    }

    @Test func downloadWithoutFileIsUnavailable() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 0))
        await #expect(throws: SpoolError.videoUnavailable(url: watch, reason: "yt-dlp produced no audio file")) {
            try await YouTubeDownloader(runner: runner).downloadAudio(sample(), to: dir)
        }
    }

    @Test func durationCapBoundary() throws {
        try DurationCap.check(sample(seconds: 90 * 60), maxMinutes: 90)
        #expect(throws: SpoolError.overDurationCap(url: watch, minutes: 90)) {
            try DurationCap.check(sample(seconds: 90 * 60 + 1), maxMinutes: 90)
        }
        #expect(SpoolError.overDurationCap(url: watch, minutes: 90).description
            == "\(watch) is longer than the 90-minute limit. Use --max-minutes to allow it.")
    }

    @Test func thumbnailStripsContentTypeParameters() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, body: Data([9]), headers: ["content-type": "image/webp; charset=binary"])
        let result = try await YouTubeDownloader(runner: FakeProcessRunner()).thumbnail(sample(), http: http)
        #expect(result?.0 == Data([9]))
        #expect(result?.1 == "image/webp")
        #expect(http.requests.first?.url.absoluteString == "https://i.ytimg.com/x.jpg")
    }

    @Test func thumbnailDefaultsToJpeg() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, body: Data([9]))
        let result = try await YouTubeDownloader(runner: FakeProcessRunner()).thumbnail(sample(), http: http)
        #expect(result?.1 == "image/jpeg")
    }

    @Test func thumbnailFailuresAreNil() async throws {
        let dl = YouTubeDownloader(runner: FakeProcessRunner())
        let bad = FakeHTTPClient()
        bad.enqueue(status: 404)
        #expect(try await dl.thumbnail(sample(), http: bad) == nil)
        let empty = FakeHTTPClient() // send throws
        #expect(try await dl.thumbnail(sample(), http: empty) == nil)
        var none = sample()
        none.thumbnailURL = nil
        #expect(try await dl.thumbnail(none, http: FakeHTTPClient()) == nil)
    }

    @Test(arguments: ["--exec=touch /tmp/x", "-f", "ftp://x/y", "file:///etc/passwd", "youtube.com/watch"])
    func nonHTTPURLsRejectedWithoutSpawning(url: String) async throws {
        let runner = FakeProcessRunner()
        let dl = YouTubeDownloader(runner: runner)
        await #expect(throws: SpoolError.videoUnavailable(url: url, reason: "Not an http(s) URL")) {
            try await dl.info(for: url)
        }
        var bad = sample()
        bad.url = url
        await #expect(throws: SpoolError.videoUnavailable(url: url, reason: "Not an http(s) URL")) {
            try await dl.downloadAudio(bad, to: FileManager.default.temporaryDirectory)
        }
        #expect(runner.calls.isEmpty)
    }

    @Test func uppercaseSchemeAccepted() async throws {
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 0, stdout: try fixtureData("ytdlp_info", "json")))
        let url = "HTTPS://www.youtube.com/watch?v=abc"
        let info = try await YouTubeDownloader(runner: runner).info(for: url)
        #expect(info.url == url)
    }
}
