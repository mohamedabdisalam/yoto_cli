import Testing
import SpoolKit
@testable import SpoolCLI

@Suite struct EventPrinterTests {
    let printer = EventPrinter(title: "Bedtime")
    let video = VideoInfo(url: "https://youtu.be/abc", id: "abc", title: "Moon Song", durationSeconds: 205)

    @Test func formatsProgressEvents() {
        #expect(printer.line(for: .resolving(url: "https://youtu.be/abc")) == "Resolving https://youtu.be/abc…")
        #expect(printer.line(for: .resolved(video)) == "Found \"Moon Song\" (3:25)")
        #expect(printer.line(for: .downloading(title: "Moon Song")) == "Downloading \"Moon Song\"…")
        #expect(printer.line(for: .uploading(title: "Moon Song")) == "Uploading \"Moon Song\"…")
        #expect(printer.line(for: .transcoding(title: "Moon Song"))
                == "Waiting for Yoto to transcode \"Moon Song\"…")
        #expect(printer.line(for: .uploadingCover) == "Uploading cover…")
        #expect(printer.line(for: .creating(title: "Bedtime")) == "Creating playlist \"Bedtime\"…")
    }

    @Test func formatsCreated() {
        #expect(printer.line(for: .created(cardId: "c123"))
                == "Created \"Bedtime\" (c123). Link it to a card in the Yoto app.")
    }

    @Test func formatsDryRunPlan() {
        let second = VideoInfo(url: "u2", id: "2", title: "Stars", durationSeconds: 3725)
        let plan = printer.line(for: .dryRunPlan(title: "Bedtime", videos: [video, second]))
        #expect(plan == """
        Plan for "Bedtime" (2 tracks):
          1. Moon Song (3:25)
          2. Stars (1:02:05)
        Total: 1:05:30
        Dry run: nothing was uploaded.
        """)
    }

    @Test func formatsDurations() {
        #expect(EventPrinter.duration(0) == "0:00")
        #expect(EventPrinter.duration(59) == "0:59")
        #expect(EventPrinter.duration(600) == "10:00")
        #expect(EventPrinter.duration(3600) == "1:00:00")
    }
}
