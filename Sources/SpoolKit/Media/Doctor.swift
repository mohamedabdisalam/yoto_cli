import Foundation

public struct DoctorReport: Sendable {
    public var ytDlpVersion: String?
    public var ffmpegPresent: Bool
    public var ytDlpOutdated: Bool
    public var clientIDPresent: Bool
    public var signedIn: Bool

    public init(ytDlpVersion: String?, ffmpegPresent: Bool, ytDlpOutdated: Bool,
                clientIDPresent: Bool, signedIn: Bool) {
        self.ytDlpVersion = ytDlpVersion
        self.ffmpegPresent = ffmpegPresent
        self.ytDlpOutdated = ytDlpOutdated
        self.clientIDPresent = clientIDPresent
        self.signedIn = signedIn
    }
}

public enum Doctor {
    public static let updateHint = "brew upgrade yt-dlp"
    static let maxAgeDays = 60

    public static func check(
        runner: ProcessRunner, now: Date, clientIDPresent: Bool, signedIn: Bool
    ) async -> DoctorReport {
        var version: String?
        if let result = try? await runner.run("yt-dlp", ["--version"]), result.exitCode == 0 {
            let text = String(decoding: result.stdout, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            version = text.isEmpty ? nil : text
        }
        var ffmpeg = false
        if let result = try? await runner.run("ffmpeg", ["-version"]) {
            ffmpeg = result.exitCode == 0
        }
        let outdated = version.map { isOutdated($0, now: now) } ?? false
        return DoctorReport(ytDlpVersion: version, ffmpegPresent: ffmpeg, ytDlpOutdated: outdated,
                            clientIDPresent: clientIDPresent, signedIn: signedIn)
    }

    /// Unparsable versions count as outdated.
    static func isOutdated(_ version: String, now: Date) -> Bool {
        let parts = version.split(separator: ".").prefix(3).compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard parts.count == 3,
              let released = calendar.date(from: DateComponents(
                  year: parts[0], month: parts[1], day: parts[2])),
              let cutoff = calendar.date(byAdding: .day, value: -maxAgeDays, to: now)
        else { return true }
        return released < cutoff
    }
}
