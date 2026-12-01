import Foundation

/// Adds chapters to a playlist read back from Yoto, keeping everything else exactly as it was.
public enum PlaylistAppender {
    /// Fields Yoto owns; they are not sent back on update.
    static let serverFields = ["createdAt", "updatedAt", "userId", "deleted"]
    private static let keyAlphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")

    public static func chapterTitles(_ card: JSONValue) -> [String] {
        chapters(card).compactMap { $0["title"]?.stringValue }
    }

    public static func chapterKeys(_ card: JSONValue) -> [String] {
        chapters(card).compactMap { $0["key"]?.stringValue }
    }

    /// The form titles are compared in for the duplicate rule.
    public static func normalized(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func randomKey() -> String {
        String((0..<9).map { _ in keyAlphabet.randomElement()! })
    }

    /// `card` with one chapter per track appended (shaped as `ContentBuilder` does), server fields
    /// removed, `cardId` set and `metadata.media` totals recomputed over every track.
    public static func append(_ tracks: [TranscodedTrack], to card: JSONValue, cardId: String,
                              makeKey: () -> String = PlaylistAppender.randomKey) -> JSONValue {
        var out = card
        for field in serverFields { out[field] = nil }
        out["cardId"] = .string(cardId)

        var list = chapters(card)
        var usedKeys = Set(list.flatMap { chapter -> [String] in
            let trackKeys = (chapter["tracks"]?.arrayValue ?? []).compactMap { $0["key"]?.stringValue }
            return [chapter["key"]?.stringValue].compactMap { $0 } + trackKeys
        })
        let display = JSONValue.object(["icon16x16": .string(ContentBuilder.defaultIcon)])
        for t in tracks {
            var key = makeKey()
            while usedKeys.contains(key) { key = makeKey() }
            usedKeys.insert(key)
            let label = JSONValue.string(String(list.count + 1))
            let track = JSONValue.object([
                "key": .string(key), "title": .string(t.title), "trackUrl": .string("yoto:#\(t.sha256)"),
                "duration": .int(t.duration), "fileSize": .int(t.fileSize), "channels": .string(t.channels),
                "format": .string(t.format), "type": .string("audio"), "overlayLabel": label, "display": display,
            ])
            list.append(.object([
                "key": .string(key), "title": .string(t.title), "overlayLabel": label,
                "tracks": .array([track]), "display": display,
            ]))
        }

        if out["content"] == nil { out["content"] = .object([:]) }
        out["content"]?["chapters"] = .array(list)

        let allTracks = list.flatMap { $0["tracks"]?.arrayValue ?? [] }
        let duration = allTracks.reduce(0) { $0 + ($1["duration"]?.intValue ?? 0) }
        let fileSize = allTracks.reduce(0) { $0 + ($1["fileSize"]?.intValue ?? 0) }
        if out["metadata"] == nil { out["metadata"] = .object([:]) }
        if out["metadata"]?["media"] == nil { out["metadata"]?["media"] = .object([:]) }
        out["metadata"]?["media"]?["duration"] = .int(duration)
        out["metadata"]?["media"]?["fileSize"] = .int(fileSize)
        if out["metadata"]?["media"]?["readableFileSize"] != nil {
            out["metadata"]?["media"]?["readableFileSize"] = .double((Double(fileSize) / 1_048_576 * 10).rounded() / 10)
        }
        return out
    }

    private static func chapters(_ card: JSONValue) -> [JSONValue] {
        card["content"]?["chapters"]?.arrayValue ?? []
    }
}
