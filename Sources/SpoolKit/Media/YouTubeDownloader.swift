import Foundation

public struct YouTubeDownloader: Sendable {
    private let runner: ProcessRunner

    public init(runner: ProcessRunner) {
        self.runner = runner
    }

    /// MIME type of the audio produced by `downloadAudio`.
    public static let audioContentType = "audio/mp4"

    private struct Dump: Decodable {
        var id: String
        var title: String
        var duration: Double?
        var thumbnail: String?
    }

    public func info(for url: String) async throws -> VideoInfo {
        try Self.requireHTTP(url)
        let result = try await runner.run(
            "yt-dlp", ["--dump-single-json", "--no-playlist", "--no-warnings", "--", url])
        try Self.requireSuccess(result, url: url)
        let dump: Dump
        do {
            dump = try JSONDecoder().decode(Dump.self, from: result.stdout)
        } catch {
            throw SpoolError.videoUnavailable(url: url, reason: "Unreadable yt-dlp output")
        }
        guard let duration = dump.duration else {
            throw SpoolError.videoUnavailable(url: url, reason: "No duration (live stream?)")
        }
        return VideoInfo(
            url: url, id: dump.id, title: dump.title,
            durationSeconds: Int(duration.rounded()),
            thumbnailURL: dump.thumbnail.flatMap { URL(string: $0) })
    }

    public func downloadAudio(_ info: VideoInfo, to dir: URL) async throws -> URL {
        try Self.requireHTTP(info.url)
        let result = try await runner.run("yt-dlp", [
            "--no-playlist", "-f", "bestaudio", "-x", "--audio-format", "m4a",
            "-o", dir.appendingPathComponent("%(id)s.%(ext)s").path, "--", info.url,
        ])
        try Self.requireSuccess(result, url: info.url)
        let file = dir.appendingPathComponent("\(info.id).m4a")
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw SpoolError.videoUnavailable(url: info.url, reason: "yt-dlp produced no audio file")
        }
        return file
    }

    /// Cover art is optional: any failure yields nil. Returns the body and its content type.
    public func thumbnail(_ info: VideoInfo, http: HTTPClient) async throws -> (Data, String)? {
        guard let url = info.thumbnailURL else { return nil }
        guard let response = try? await http.send(HTTPRequest(method: "GET", url: url)),
              (200..<300).contains(response.status)
        else { return nil }
        let raw = response.header("Content-Type") ?? ""
        let type = raw.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return (response.body, type.isEmpty ? "image/jpeg" : type)
    }

    /// Rejects anything that is not an absolute http(s) URL, so input can never be parsed as an option.
    private static func requireHTTP(_ url: String) throws {
        guard let parts = URLComponents(string: url),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty
        else { throw SpoolError.videoUnavailable(url: url, reason: "Not an http(s) URL") }
    }

    private static func requireSuccess(_ result: ProcessResult, url: String) throws {
        guard result.exitCode != 0 else { return }
        let lines = String(decoding: result.stderr, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let reason = lines.last(where: { $0.hasPrefix("ERROR:") }) ?? lines.last
            ?? "yt-dlp exited with code \(result.exitCode)"
        throw SpoolError.videoUnavailable(url: url, reason: reason)
    }
}
