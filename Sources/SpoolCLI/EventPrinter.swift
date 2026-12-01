import SpoolKit

/// Turns pipeline events into the lines `spool add` prints.
struct EventPrinter {
    /// The playlist title, used in the final "Created" line.
    let title: String

    func line(for event: PipelineEvent) -> String? {
        switch event {
        case .resolving(let url):
            return "Resolving \(url)…"
        case .resolved(let info):
            return "Found \"\(info.title)\" (\(Self.duration(info.durationSeconds)))"
        case .downloading(let title):
            return "Downloading \"\(title)\"…"
        case .uploading(let title):
            return "Uploading \"\(title)\"…"
        case .transcoding(let title):
            return "Waiting for Yoto to transcode \"\(title)\"…"
        case .uploadingCover:
            return "Uploading cover…"
        case .creating(let title):
            return "Creating playlist \"\(title)\"…"
        case .dryRunPlan(let title, let videos):
            return Self.plan(title: title, videos: videos)
        case .created(let cardId):
            return "Created \"\(title)\" (\(cardId)). Link it to a card in the Yoto app."
        case .foundPlaylist, .skippedDuplicate, .dryRunAppendPlan, .updating, .updated:
            return nil  // Worded in Task 5.
        }
    }

    static func plan(title: String, videos: [VideoInfo]) -> String {
        var lines = ["Plan for \"\(title)\" (\(videos.count) \(videos.count == 1 ? "track" : "tracks")):"]
        for (index, video) in videos.enumerated() {
            lines.append("  \(index + 1). \(video.title) (\(duration(video.durationSeconds)))")
        }
        lines.append("Total: \(duration(videos.reduce(0) { $0 + $1.durationSeconds }))")
        lines.append("Dry run: nothing was uploaded.")
        return lines.joined(separator: "\n")
    }

    /// `m:ss`, or `h:mm:ss` from one hour up.
    static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(pad(m)):\(pad(s))" : "\(m):\(pad(s))"
    }
}
