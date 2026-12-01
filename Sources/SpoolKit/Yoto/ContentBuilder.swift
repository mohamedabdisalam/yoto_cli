import Foundation

public enum ContentBuilder {
    public static let defaultIcon = "yoto:#aUm9i3ex3qqAMYBv-i-O-pYMKuMJGICtR3Vhf289u2Q"

    /// One chapter per track. Keys are zero-padded ("01"), overlay labels are not ("1").
    public static func make(title: String, tracks: [TranscodedTrack], coverURL: URL?) -> ContentRequest {
        let display = ContentRequest.Display(icon16x16: defaultIcon)
        let chapters = tracks.enumerated().map { index, t -> ContentRequest.Chapter in
            let n = index + 1
            let key = String(format: "%02d", n)
            let label = String(n)
            let track = ContentRequest.Track(
                key: key, title: t.title, trackUrl: "yoto:#\(t.sha256)",
                duration: t.duration, fileSize: t.fileSize, channels: t.channels, format: t.format,
                type: "audio", overlayLabel: label, display: display)
            return ContentRequest.Chapter(key: key, title: t.title, overlayLabel: label, tracks: [track], display: display)
        }
        let totalSize = tracks.reduce(0) { $0 + $1.fileSize }
        let media = ContentRequest.Media(
            duration: tracks.reduce(0) { $0 + $1.duration },
            fileSize: totalSize,
            readableFileSize: (Double(totalSize) / 1_048_576 * 10).rounded() / 10)
        return ContentRequest(
            title: title,
            content: .init(chapters: chapters),
            metadata: .init(media: media, cover: coverURL.map { .init(imageL: $0.absoluteString) }))
    }
}
