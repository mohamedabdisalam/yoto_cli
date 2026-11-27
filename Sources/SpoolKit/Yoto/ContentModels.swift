import Foundation

public struct TranscodedTrack: Sendable, Equatable {
    public var title: String
    public var sha256: String
    public var duration: Int
    public var fileSize: Int
    public var channels: String
    public var format: String

    public init(title: String, sha256: String, duration: Int, fileSize: Int, channels: String, format: String) {
        self.title = title
        self.sha256 = sha256
        self.duration = duration
        self.fileSize = fileSize
        self.channels = channels
        self.format = format
    }

    public init(title: String, sha256: String, info: TranscodedInfo) {
        self.init(title: title, sha256: sha256, duration: info.duration, fileSize: info.fileSize,
                  channels: info.channels, format: info.format)
    }
}

/// The `transcodedInfo` object of Yoto's transcode response. `channels` may be a string or a number;
/// `duration` and `fileSize` may be floating point and are rounded.
public struct TranscodedInfo: Decodable, Sendable, Equatable {
    public var duration: Int
    public var fileSize: Int
    public var channels: String
    public var format: String

    public init(duration: Int, fileSize: Int, channels: String, format: String) {
        self.duration = duration
        self.fileSize = fileSize
        self.channels = channels
        self.format = format
    }

    private enum CodingKeys: String, CodingKey { case duration, fileSize, channels, format }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = Int(try c.decode(Double.self, forKey: .duration).rounded())
        fileSize = Int(try c.decode(Double.self, forKey: .fileSize).rounded())
        format = try c.decode(String.self, forKey: .format)
        if let s = try? c.decode(String.self, forKey: .channels) {
            channels = s
        } else if let i = try? c.decode(Int.self, forKey: .channels) {
            channels = String(i)
        } else {
            let d = try c.decode(Double.self, forKey: .channels)
            channels = d == d.rounded() ? String(Int(d)) : String(d)
        }
    }
}

public struct ContentRequest: Encodable, Sendable, Equatable {
    public struct Display: Encodable, Sendable, Equatable {
        public var icon16x16: String
    }
    public struct Track: Encodable, Sendable, Equatable {
        public var key: String
        public var title: String
        public var trackUrl: String
        public var duration: Int
        public var fileSize: Int
        public var channels: String
        public var format: String
        public var type: String
        public var overlayLabel: String
        public var display: Display
    }
    public struct Chapter: Encodable, Sendable, Equatable {
        public var key: String
        public var title: String
        public var overlayLabel: String
        public var tracks: [Track]
        public var display: Display
    }
    public struct Content: Encodable, Sendable, Equatable {
        public var chapters: [Chapter]
    }
    public struct Media: Encodable, Sendable, Equatable {
        public var duration: Int
        public var fileSize: Int
        public var readableFileSize: Double
    }
    public struct Cover: Encodable, Sendable, Equatable {
        public var imageL: String
    }
    public struct Metadata: Encodable, Sendable, Equatable {
        public var media: Media
        public var cover: Cover?
    }

    public var title: String
    public var content: Content
    public var metadata: Metadata
}
