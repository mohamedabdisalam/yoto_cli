/// Progress reported by `AddPipeline.run`. Failures are not events: they finish the stream by throwing.
public enum PipelineEvent: Sendable, Equatable {
    case resolving(url: String)
    case resolved(VideoInfo)
    case downloading(title: String)
    case uploading(title: String)
    case transcoding(title: String)
    case uploadingCover
    case creating(title: String)
    case dryRunPlan(title: String, videos: [VideoInfo])
    case created(cardId: String)
    case foundPlaylist(title: String, cardId: String, chapters: Int)
    case skippedDuplicate(title: String)
    case dryRunAppendPlan(title: String, existing: [String], adding: [VideoInfo])
    case updating(title: String)
    case updated(cardId: String, added: Int, total: Int)
}
