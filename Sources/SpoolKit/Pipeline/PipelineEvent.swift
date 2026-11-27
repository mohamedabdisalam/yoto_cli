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
}
