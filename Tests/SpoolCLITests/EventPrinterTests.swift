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

@Suite struct EventPrinterAppendTests {
    let printer = EventPrinter(title: "JoJo ThanksGiving")

    @Test func formatsFoundPlaylist() {
        #expect(printer.line(for: .foundPlaylist(title: "JoJo ThanksGiving", cardId: "c1", chapters: 3))
                == "Found playlist \"JoJo ThanksGiving\" (c1, 3 tracks)")
        #expect(printer.line(for: .foundPlaylist(title: "JoJo ThanksGiving", cardId: "c1", chapters: 1))
                == "Found playlist \"JoJo ThanksGiving\" (c1, 1 track)")
    }

    @Test func formatsSkippedAndUpdating() {
        #expect(printer.line(for: .skippedDuplicate(title: "Moon Song"))
                == "Skipping \"Moon Song\": already on the playlist")
        #expect(printer.line(for: .updating(title: "JoJo ThanksGiving"))
                == "Updating playlist \"JoJo ThanksGiving\"…")
    }

    @Test func formatsUpdated() {
        #expect(printer.line(for: .updated(cardId: "c1", added: 1, total: 4))
                == "Added 1 track to \"JoJo ThanksGiving\" (c1). It now has 4 tracks.")
        #expect(printer.line(for: .updated(cardId: "c1", added: 2, total: 5))
                == "Added 2 tracks to \"JoJo ThanksGiving\" (c1). It now has 5 tracks.")
        #expect(printer.line(for: .updated(cardId: "c1", added: 1, total: 1))
                == "Added 1 track to \"JoJo ThanksGiving\" (c1). It now has 1 track.")
    }

    @Test func formatsDryRunAppendPlan() {
        let c = VideoInfo(url: "https://youtu.be/c", id: "c", title: "C", durationSeconds: 65)
        #expect(printer.line(for: .dryRunAppendPlan(title: "JoJo ThanksGiving", existing: ["A", "B"], adding: [c])) == """
            Plan for "JoJo ThanksGiving":
              Already on it (2):
                1. A
                2. B
              Adding (1):
                3. C (1:05)
            Dry run: nothing was uploaded or changed.
            """)
    }
}
