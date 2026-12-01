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
        let name = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SpoolError.emptyTitle }
        var seen = Set<String>()
        let urls = options.urls.filter { seen.insert($0).inserted }
        guard !urls.isEmpty else { throw SpoolError.noURLs }
        switch options.target {
        case .new:
            try await createNew(title: name, urls: urls, options: options, emit: emit)
        case .existing:
            try await appendExisting(query: name, urls: urls, options: options, emit: emit)
        }
    }

    private func createNew(title: String, urls: [String], options: AddOptions,
                           emit: (PipelineEvent) -> Void) async throws {
        // Built before any video work so a real run without sign-in fails fast; never for a dry run.
        let yoto: YotoClient? = options.dryRun ? nil : try makeYoto()
        let videos = try await resolveAll(urls, maxMinutes: options.maxMinutes, emit: emit)
        guard let yoto else {
            emit(.dryRunPlan(title: title, videos: videos))
            return
        }

        let tracks = try await inRunDirectory { dir in
            try await transcodeAll(videos, yoto: yoto, in: dir, emit: emit)
        }

        let coverURL = try await cover(for: videos[0], yoto: yoto, emit: emit)
        try Task.checkCancellation()
        emit(.creating(title: title))
        let cardId = try await step("Creating playlist", title) {
            try await yoto.createContent(ContentBuilder.make(title: title, tracks: tracks, coverURL: coverURL))
        }
        emit(.created(cardId: cardId))
    }

    /// Adds the videos to the end of one of the author's playlists. Nothing is written unless every
    /// new video transcoded; the playlist is re-read just before writing, backed up, then verified.
    private func appendExisting(query: String, urls: [String], options: AddOptions,
                                emit: (PipelineEvent) -> Void) async throws {
        // Even a dry run needs Yoto here: it shows what is already on the playlist.
        let yoto = try makeYoto()
        let target = try PlaylistFinder.find(query, in: try await yoto.listMine())
        let cardId = target.cardId
        let title = target.title
        let current = try await yoto.getContent(cardId: cardId)
        let existingTitles = PlaylistAppender.chapterTitles(current)
        emit(.foundPlaylist(title: title, cardId: cardId, chapters: PlaylistAppender.chapterKeys(current).count))

        let videos = try await resolveAll(urls, maxMinutes: options.maxMinutes, emit: emit)
        var taken = Set(existingTitles.map(PlaylistAppender.normalized))
        var adding: [VideoInfo] = []
        for info in videos {
            if taken.insert(PlaylistAppender.normalized(info.title)).inserted {
                adding.append(info)
            } else {
                emit(.skippedDuplicate(title: info.title))
            }
        }
        guard !adding.isEmpty else { throw SpoolError.nothingToAdd }

        if options.dryRun {
            emit(.dryRunAppendPlan(title: title, existing: existingTitles, adding: adding))
            return
        }

        var tracks = try await inRunDirectory { dir in
            try await transcodeAll(adding, yoto: yoto, in: dir, emit: emit)
        }

        // Downloads take minutes: append to a fresh copy so edits made in the app meanwhile survive.
        try Task.checkCancellation()
        let fresh = try await yoto.getContent(cardId: cardId)
        let freshTitles = Set(PlaylistAppender.chapterTitles(fresh).map(PlaylistAppender.normalized))
        tracks = tracks.filter { track in
            guard freshTitles.contains(PlaylistAppender.normalized(track.title)) else { return true }
            emit(.skippedDuplicate(title: track.title))
            return false
        }
        guard !tracks.isEmpty else { throw SpoolError.nothingToAdd }

        let backup = try PlaylistBackup.write(fresh, cardId: cardId, to: backupRoot, now: Date())
        let updated = PlaylistAppender.append(tracks, to: fresh, cardId: cardId)
        try Task.checkCancellation()
        emit(.updating(title: title))
        // From here the playlist may already have changed, so every failure names the backup.
        let after: JSONValue
        do {
            try await yoto.updateContent(updated)
            after = try await yoto.getContent(cardId: cardId)
        } catch {
            let reason = error is CancellationError ? "stopped before it could be checked" : SpoolError.message(for: error)
            throw SpoolError.updateUncertain(cardId: cardId, backup: backup.path, underlying: reason)
        }

        let expected = PlaylistAppender.chapterKeys(updated)
        guard PlaylistAppender.chapterKeys(after) == expected else {
            throw SpoolError.verifyFailed(cardId: cardId, backup: backup.path)
        }
        emit(.updated(cardId: cardId, added: tracks.count, total: expected.count))
    }

    /// Resolves every URL, then checks every video against the duration cap.
    private func resolveAll(_ urls: [String], maxMinutes: Int,
                            emit: (PipelineEvent) -> Void) async throws -> [VideoInfo] {
        var videos: [VideoInfo] = []
        for url in urls {
            emit(.resolving(url: url))
            let info = try await downloader.info(for: url)
            emit(.resolved(info))
            videos.append(info)
        }
        for info in videos {
            try DurationCap.check(info, maxMinutes: maxMinutes)
        }
        return videos
    }

    /// Runs `body` in a fresh `tempRoot/<UUID>` directory that is removed on every exit path.
    private func inRunDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        return try await body(dir)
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
