import Foundation

public struct VideoInfo: Sendable, Equatable {
    public var url: String
    public var id: String
    public var title: String
    public var durationSeconds: Int
    public var thumbnailURL: URL?

    public init(url: String, id: String, title: String, durationSeconds: Int, thumbnailURL: URL? = nil) {
        self.url = url
        self.id = id
        self.title = title
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
    }
}

public enum DurationCap {
    public static let defaultMinutes = 90

    /// Throws when the video is strictly longer than `maxMinutes`.
    public static func check(_ info: VideoInfo, maxMinutes: Int) throws {
        if info.durationSeconds > maxMinutes * 60 {
            throw SpoolError.overDurationCap(url: info.url, minutes: maxMinutes)
        }
    }
}
