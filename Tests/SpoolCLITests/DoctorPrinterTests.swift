import Testing
import SpoolKit
@testable import SpoolCLI

@Suite struct DoctorPrinterTests {
    @Test func allGood() {
        let report = DoctorReport(ytDlpVersion: "2026.11.01", ffmpegPresent: true, ytDlpOutdated: false,
                                  clientIDPresent: true, signedIn: true)
        let lines = DoctorPrinter.lines(for: report)
        #expect(lines == [
            "✓ yt-dlp 2026.11.01",
            "✓ ffmpeg",
            "✓ Client ID configured",
            "✓ Signed in",
        ])
        #expect(DoctorPrinter.isHealthy(report))
    }

    @Test func everythingMissing() {
        let report = DoctorReport(ytDlpVersion: nil, ffmpegPresent: false, ytDlpOutdated: false,
                                  clientIDPresent: false, signedIn: false)
        let lines = DoctorPrinter.lines(for: report)
        #expect(lines == [
            "✗ yt-dlp not found (brew install yt-dlp)",
            "✗ ffmpeg not found (brew install ffmpeg)",
            "✗ No client ID (run `spool auth login` or set SPOOL_CLIENT_ID)",
            "✗ Not signed in (run `spool auth login`)",
        ])
        #expect(!DoctorPrinter.isHealthy(report))
    }

    @Test func outdatedYtDlp() {
        let report = DoctorReport(ytDlpVersion: "2024.01.01", ffmpegPresent: true, ytDlpOutdated: true,
                                  clientIDPresent: true, signedIn: true)
        #expect(DoctorPrinter.lines(for: report).first
                == "✗ yt-dlp 2024.01.01 is outdated: run brew upgrade yt-dlp")
        #expect(!DoctorPrinter.isHealthy(report))
    }
}
