import Foundation

/// A private copy of a playlist taken just before spool overwrites it.
public enum PlaylistBackup {
    /// Writes `<dir>/<cardId>-<yyyyMMdd'T'HHmmss UTC>.json` with mode 0600 and returns its URL.
    public static func write(_ card: JSONValue, cardId: String, to dir: URL, now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        let safeId = cardId.replacingOccurrences(of: "/", with: "_")
        let url = dir.appendingPathComponent("\(safeId)-\(formatter.string(from: now)).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try AtomicFile.write(try encoder.encode(card), to: url)
        return url
    }
}
