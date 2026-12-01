import Foundation

/// Where the videos go: a new playlist with this title, or an existing one found by title or card ID.
public enum AddTarget: Sendable, Equatable {
    case new(title: String)
    case existing(query: String)
}

public struct AddOptions: Sendable {
    public var urls: [String]
    public var target: AddTarget
    public var dryRun: Bool
    public var maxMinutes: Int

    public init(urls: [String], target: AddTarget, dryRun: Bool, maxMinutes: Int = DurationCap.defaultMinutes) {
        self.urls = urls
        self.target = target
        self.dryRun = dryRun
        self.maxMinutes = maxMinutes
    }

    /// A new playlist called `title`.
    public init(urls: [String], title: String, dryRun: Bool, maxMinutes: Int = DurationCap.defaultMinutes) {
        self.init(urls: urls, target: .new(title: title), dryRun: dryRun, maxMinutes: maxMinutes)
    }

    /// The new playlist's title, or the `--to` query.
    public var title: String {
        switch target {
        case .new(let title): return title
        case .existing(let query): return query
        }
    }
}

/// Turns YouTube URLs into one new playlist, or adds them to an existing one: resolve and
/// cap-check everything, then download, upload and transcode each video in turn, then write.
public struct AddPipeline: Sendable {
    private let downloader: YouTubeDownloader
    private let makeYoto: @Sendable () throws -> YotoClient
    private let http: HTTPClient
    private let tempRoot: URL
    private let backupRoot: URL

    /// `http` fetches thumbnails; each run works in its own `tempRoot/<UUID>` directory; a copy of an
    /// existing playlist is saved under `backupRoot` before it is overwritten.
    public init(downloader: YouTubeDownloader, yoto: YotoClient, http: HTTPClient, tempRoot: URL, backupRoot: URL) {
        self.init(downloader: downloader, http: http, tempRoot: tempRoot, backupRoot: backupRoot, yoto: { yoto })
    }

    /// `yoto` is only called when Yoto is needed, so a `.new` dry run needs no client ID or sign-in.
    public init(downloader: YouTubeDownloader, http: HTTPClient, tempRoot: URL, backupRoot: URL,
                yoto: @Sendable @escaping () throws -> YotoClient) {
        self.downloader = downloader
        self.makeYoto = yoto
        self.http = http
        self.tempRoot = tempRoot
        self.backupRoot = backupRoot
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
        guard case .new = options.target else { throw SpoolError.nothingToAdd }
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

        let tracks = try await transcodeAll(videos, yoto: yoto, in: dir, emit: emit)

        let coverURL = try await cover(for: videos[0], yoto: yoto, emit: emit)
        try Task.checkCancellation()
        emit(.creating(title: title))
        let cardId = try await step("Creating playlist", title) {
            try await yoto.createContent(ContentBuilder.make(title: title, tracks: tracks, coverURL: coverURL))
        }
        emit(.created(cardId: cardId))
    }

    /// Downloads, uploads and transcodes each video in turn into `dir`.
    private func transcodeAll(_ videos: [VideoInfo], yoto: YotoClient, in dir: URL,
                              emit: (PipelineEvent) -> Void) async throws -> [TranscodedTrack] {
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
        return tracks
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
