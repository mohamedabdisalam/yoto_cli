import Foundation

public struct AddOptions: Sendable {
    public var urls: [String]
    public var title: String
    public var dryRun: Bool
    public var maxMinutes: Int

    public init(urls: [String], title: String, dryRun: Bool, maxMinutes: Int = DurationCap.defaultMinutes) {
        self.urls = urls
        self.title = title
        self.dryRun = dryRun
        self.maxMinutes = maxMinutes
    }
}

/// Turns YouTube URLs into one new playlist: resolve and cap-check everything, then
/// download, upload and transcode each video in turn, then add a cover and create the card.
public struct AddPipeline: Sendable {
    private let downloader: YouTubeDownloader
    private let yoto: YotoClient
    private let http: HTTPClient
    private let tempRoot: URL

    /// `http` fetches thumbnails; each run works in its own `tempRoot/<UUID>` directory.
    public init(downloader: YouTubeDownloader, yoto: YotoClient, http: HTTPClient, tempRoot: URL) {
        self.downloader = downloader
        self.yoto = yoto
        self.http = http
        self.tempRoot = tempRoot
    }

    /// Errors finish the stream by throwing. Ending iteration early cancels the run.
    public func run(_ options: AddOptions) -> AsyncThrowingStream<PipelineEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await work(options) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func work(_ options: AddOptions, emit: (PipelineEvent) -> Void) async throws {
        let title = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw SpoolError.emptyTitle }
        var seen = Set<String>()
        let urls = options.urls.filter { seen.insert($0).inserted }
        guard !urls.isEmpty else { throw SpoolError.noURLs }

        var videos: [VideoInfo] = []
        for url in urls {
            emit(.resolving(url: url))
            let info = try await downloader.info(for: url)
            emit(.resolved(info))
            videos.append(info)
        }
        for info in videos {
            try DurationCap.check(info, maxMinutes: options.maxMinutes)
        }
        if options.dryRun {
            emit(.dryRunPlan(title: title, videos: videos))
            return
        }

        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        var tracks: [TranscodedTrack] = []
        for info in videos {
            try Task.checkCancellation()
            emit(.downloading(title: info.title))
            let file = try await downloader.downloadAudio(info, to: dir)
            emit(.uploading(title: info.title))
            let upload = try await yoto.requestUploadURL()
            if let target = upload.uploadURL {
                try await yoto.putAudio(file, to: target, contentType: YouTubeDownloader.audioContentType)
            }
            emit(.transcoding(title: info.title))
            tracks.append(try await yoto.waitForTranscode(
                uploadId: upload.uploadId, title: info.title,
                schedule: .forDuration(seconds: info.durationSeconds)))
        }

        let coverURL = try await cover(for: videos[0], emit: emit)
        try Task.checkCancellation()
        emit(.creating(title: title))
        let cardId = try await yoto.createContent(
            ContentBuilder.make(title: title, tracks: tracks, coverURL: coverURL))
        emit(.created(cardId: cardId))
    }

    /// Cover art is optional: any failure other than cancellation means no cover.
    private func cover(for info: VideoInfo, emit: (PipelineEvent) -> Void) async throws -> URL? {
        guard let (data, type) = try? await downloader.thumbnail(info, http: http) else { return nil }
        try Task.checkCancellation()
        emit(.uploadingCover)
        let url = try? await yoto.uploadCover(imageData: data, contentType: type)
        try Task.checkCancellation()
        return url
    }
}
