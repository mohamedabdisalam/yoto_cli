import SpoolKit

/// Formats a `DoctorReport` as ✓/✗ lines.
enum DoctorPrinter {
    static func lines(for report: DoctorReport) -> [String] {
        var lines: [String] = []
        switch (report.ytDlpVersion, report.ytDlpOutdated) {
        case (nil, _): lines.append("✗ yt-dlp not found (brew install yt-dlp)")
        case (let version?, true): lines.append("✗ yt-dlp \(version) is outdated: run \(Doctor.updateHint)")
        case (let version?, false): lines.append("✓ yt-dlp \(version)")
        }
        lines.append(report.ffmpegPresent ? "✓ ffmpeg" : "✗ ffmpeg not found (brew install ffmpeg)")
        lines.append(report.clientIDPresent
                     ? "✓ Client ID configured"
                     : "✗ No client ID (run `spool auth login` or set SPOOL_CLIENT_ID)")
        lines.append(report.signedIn ? "✓ Signed in" : "✗ Not signed in (run `spool auth login`)")
        return lines
    }

    static func isHealthy(_ report: DoctorReport) -> Bool {
        report.ytDlpVersion != nil && !report.ytDlpOutdated && report.ffmpegPresent
            && report.clientIDPresent && report.signedIn
    }
}
