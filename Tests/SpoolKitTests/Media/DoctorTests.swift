import Foundation
import Testing
@testable import SpoolKit

private let now: Date = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c.date(from: DateComponents(year: 2026, month: 11, day: 27))!
}()

private func report(version: String?, ffmpeg: Bool = true) async -> DoctorReport {
    let runner = FakeProcessRunner()
    if let version {
        runner.stub("yt-dlp", result: ProcessResult(exitCode: 0, stdout: Data((version + "\n").utf8)))
    }
    if ffmpeg { runner.stub("ffmpeg", result: ProcessResult(exitCode: 0)) }
    return await Doctor.check(runner: runner, now: now, clientIDPresent: true, signedIn: false)
}

@Suite struct DoctorTests {
    @Test func recentVersionIsCurrent() async {
        let r = await report(version: "2026.10.01")
        #expect(r.ytDlpVersion == "2026.10.01")
        #expect(!r.ytDlpOutdated)
        #expect(r.ffmpegPresent)
        #expect(r.clientIDPresent)
        #expect(!r.signedIn)
    }

    @Test func oldVersionIsOutdated() async {
        #expect(await report(version: "2026.08.01").ytDlpOutdated)
    }

    @Test func nightlySuffixParsesFirstThreeParts() async {
        #expect(await !report(version: "2026.10.01.232801").ytDlpOutdated)
        #expect(await report(version: "2026.01.01.232801").ytDlpOutdated)
    }

    @Test func sixtyDayBoundary() async {
        #expect(await !report(version: "2026.09.28").ytDlpOutdated) // exactly 60 days
        #expect(await report(version: "2026.09.27").ytDlpOutdated)
    }

    @Test func unparsableVersionIsOutdated() async {
        let r = await report(version: "garbage")
        #expect(r.ytDlpVersion == "garbage")
        #expect(r.ytDlpOutdated)
    }

    @Test func missingToolsNeverThrow() async {
        let r = await report(version: nil, ffmpeg: false)
        #expect(r.ytDlpVersion == nil)
        #expect(!r.ytDlpOutdated)
        #expect(!r.ffmpegPresent)
        #expect(Doctor.updateHint == "brew upgrade yt-dlp")
    }
}
