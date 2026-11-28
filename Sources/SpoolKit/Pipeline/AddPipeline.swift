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
    private let makeYoto: @Sendable () throws -> YotoClient
    private let http: HTTPClient
    private let tempRoot: URL

    /// `http` fetches thumbnails; each run works in its own `tempRoot/<UUID>` directory.
    public init(downloader: YouTubeDownloader, yoto: YotoClient, http: HTTPClient, tempRoot: URL) {
        self.init(downloader: downloader, http: http, tempRoot: tempRoot, yoto: { yoto })
    }

    /// `yoto` is only called for a real run, so a dry run needs no client ID or sign-in.
    public init(downloader: YouTubeDownloader, http: HTTPClient, tempRoot: URL,
                yoto: @Sendable @escaping () throws -> YotoClient) {
        self.downloader = downloader
        self.makeYoto = yoto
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
        // Built before any video work so a real run without sign-in fails fast; never for a dry run.
        let yoto: YotoClient? = options.dryRun ? nil : try makeYoto()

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
        guard let yoto else {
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
            let file = try await step("Downloading", info.title) {
                try await downloader.downloadAudio(info, to: dir)
            }
            emit(.uploading(title: info.title))
            let uploadId = try await step("Uploading", info.title) {
                let upload = try await yoto.requestUploadURL()
                if let target = upload.uploadURL {
                    try await yoto.putAudio(file, to: target, contentType: YouTubeDownloader.audioContentType)
                }
                return upload.uploadId
            }
            emit(.transcoding(title: info.title))
            tracks.append(try await step("Transcoding", info.title) {
                try await yoto.waitForTranscode(
                    uploadId: uploadId, title: info.title,
                    schedule: .forDuration(seconds: info.durationSeconds))
            })
        }

        let coverURL = try await cover(for: videos[0], yoto: yoto, emit: emit)
        try Task.checkCancellation()
        emit(.creating(title: title))
        let cardId = try await step("Creating playlist", title) {
            try await yoto.createContent(ContentBuilder.make(title: title, tracks: tracks, coverURL: coverURL))
        }
        emit(.created(cardId: cardId))
    }

    /// Names the failed step and video (or playlist) in any error from `body`, except
    /// cancellation and errors that already name the video.
    private func step<T>(_ name: String, _ title: String, _ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            switch error as? SpoolError {
            case .videoUnavailable, .overDurationCap, .transcodeTimeout, .stepFailed:
                throw error
            default:
                throw SpoolError.stepFailed(step: name, title: title, underlying: SpoolError.message(for: error))
            }
        }
    }

    /// Cover art is optional: any failure other than cancellation means no cover.
    private func cover(for info: VideoInfo, yoto: YotoClient, emit: (PipelineEvent) -> Void) async throws -> URL? {
        guard let (data, type) = try? await downloader.thumbnail(info, http: http) else { return nil }
        try Task.checkCancellation()
        emit(.uploadingCover)
        let url = try? await yoto.uploadCover(imageData: data, contentType: type)
        try Task.checkCancellation()
        return url
    }
}
