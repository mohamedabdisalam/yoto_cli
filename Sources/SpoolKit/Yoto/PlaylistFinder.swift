/// Picks the playlist `--to` refers to, only ever from the author's own playlists.
public enum PlaylistFinder {
    /// An exact card ID wins; otherwise an exact title match after trimming (case-sensitive).
    public static func find(_ query: String, in cards: [CardSummary]) throws -> CardSummary {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let byId = cards.first(where: { $0.cardId == q }) { return byId }
        let byTitle = cards.filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == q }
        switch byTitle.count {
        case 0: throw SpoolError.playlistNotFound(query)
        case 1: return byTitle[0]
        default: throw SpoolError.playlistAmbiguous(byTitle)
        }
    }
}
