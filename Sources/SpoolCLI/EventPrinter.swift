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
        case .foundPlaylist(let found, let cardId, let chapters):
            return "Found playlist \"\(found)\" (\(cardId), \(Self.tracks(chapters)))"
        case .skippedDuplicate(let skipped):
            return "Skipping \"\(skipped)\": already on the playlist"
        case .updating(let playlist):
            return "Updating playlist \"\(playlist)\"…"
        case .updated(let cardId, let added, let total):
            return "Added \(Self.tracks(added)) to \"\(title)\" (\(cardId)). It now has \(Self.tracks(total))."
        case .dryRunAppendPlan(let playlist, let existing, let adding):
            return Self.appendPlan(title: playlist, existing: existing, adding: adding)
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

    static func appendPlan(title: String, existing: [String], adding: [VideoInfo]) -> String {
        var lines = ["Plan for \"\(title)\":", "  Already on it (\(existing.count)):"]
        for (index, name) in existing.enumerated() {
            lines.append("    \(index + 1). \(name)")
        }
        lines.append("  Adding (\(adding.count)):")
        for (index, video) in adding.enumerated() {
            lines.append("    \(existing.count + index + 1). \(video.title) (\(duration(video.durationSeconds)))")
        }
        lines.append("Dry run: nothing was uploaded or changed.")
        return lines.joined(separator: "\n")
    }

    /// "1 track", "2 tracks".
    static func tracks(_ n: Int) -> String {
        n == 1 ? "1 track" : "\(n) tracks"
    }

    /// `m:ss`, or `h:mm:ss` from one hour up.
    static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(pad(m)):\(pad(s))" : "\(m):\(pad(s))"
    }
}
