import Foundation
import Testing
@testable import SpoolKit

/// Opt-in end-to-end test against the real account. Creates a `[spool test] …` playlist and always
/// deletes the card this run created. Run with:
/// `YOTO_LIVE=1 SPOOL_LIVE_VIDEO=<url> swift test --filter SpoolLiveTests`
@Suite struct LiveAddTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["YOTO_LIVE"] == "1"))
    func addCreatesPlayableCardThenDeletesIt() async throws {
        let env = ProcessInfo.processInfo.environment
        let video = try #require(env["SPOOL_LIVE_VIDEO"], "Set SPOOL_LIVE_VIDEO to a short, child-appropriate video URL")

        let live = LiveEnvironment.make()
        // One TokenManager shared by everything: refresh tokens are single-use.
        let tokens = try live.tokenManager()
        let yoto = YotoClient(http: live.http, tokens: tokens)
        let pipeline = AddPipeline(downloader: YouTubeDownloader(runner: live.runner), yoto: yoto,
                                   http: live.http, tempRoot: live.paths.temp,
                                   backupRoot: live.paths.backups)
        let title = "[spool test] " + ISO8601DateFormatter().string(from: Date())

        var createdCardId: String?
        do {
            let options = AddOptions(urls: [video], title: title, dryRun: false)
            for try await event in pipeline.run(options) {
                if case .created(let cardId) = event { createdCardId = cardId }
            }
            let cardId = try #require(createdCardId, "Pipeline finished without a .created event")
            let mine = try await yoto.listMine()
            #expect(mine.contains { $0.cardId == cardId && $0.title == title })
        } catch {
            // Failure after creation: still clean up, then surface the original error.
            if let cardId = createdCardId { await cleanUp(cardId, yoto) }
            throw error
        }

        let cardId = try #require(createdCardId)
        guard await cleanUp(cardId, yoto) else { return }
        let after = try await yoto.listMine()
        #expect(!after.contains { $0.cardId == cardId })
    }

    /// Creates a playlist with one clip, appends a second with `--to <cardId>`, checks the first
    /// chapter is untouched, then deletes the playlist. Needs `SPOOL_LIVE_VIDEO` and `SPOOL_LIVE_VIDEO_2`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["YOTO_LIVE"] == "1"))
    func appendAddsChapterKeepingFirst() async throws {
        let env = ProcessInfo.processInfo.environment
        let first = try #require(env["SPOOL_LIVE_VIDEO"], "Set SPOOL_LIVE_VIDEO to a short, child-appropriate video URL")
        let second = try #require(env["SPOOL_LIVE_VIDEO_2"], "Set SPOOL_LIVE_VIDEO_2 to a second short, child-appropriate video URL")

        let live = LiveEnvironment.make()
        // One TokenManager shared by everything: refresh tokens are single-use.
        let tokens = try live.tokenManager()
        let yoto = YotoClient(http: live.http, tokens: tokens)
        let pipeline = AddPipeline(downloader: YouTubeDownloader(runner: live.runner), yoto: yoto,
                                   http: live.http, tempRoot: live.paths.temp,
                                   backupRoot: live.paths.backups)
        let title = "[spool test] " + ISO8601DateFormatter().string(from: Date())

        var createdCardId: String?
        do {
            for try await event in pipeline.run(AddOptions(urls: [first], title: title, dryRun: false)) {
                if case .created(let cardId) = event { createdCardId = cardId }
            }
            let cardId = try #require(createdCardId, "Pipeline finished without a .created event")
            let before = try await yoto.getContent(cardId: cardId)
            let firstChapter = try #require(before["content"]?["chapters"]?.arrayValue?.first)

            var updated: PipelineEvent?
            let append = AddOptions(urls: [second], target: .existing(query: cardId), dryRun: false)
            for try await event in pipeline.run(append) {
                if case .updated = event { updated = event }
            }
            #expect(updated == .updated(cardId: cardId, added: 1, total: 2))

            let after = try await yoto.getContent(cardId: cardId)
            let chapters = after["content"]?["chapters"]?.arrayValue ?? []
            #expect(chapters.count == 2)
            #expect(chapters.first == firstChapter)
        } catch {
            if let cardId = createdCardId { await cleanUp(cardId, yoto) }
            throw error
        }

        let cardId = try #require(createdCardId)
        guard await cleanUp(cardId, yoto) else { return }
        let gone = try await yoto.listMine()
        #expect(!gone.contains { $0.cardId == cardId })
    }

    /// Deletes the card this run created; on failure, records its ID so it can be removed by hand.
    @discardableResult
    private func cleanUp(_ cardId: String, _ yoto: YotoClient) async -> Bool {
        do {
            try await yoto.deleteContent(cardId: cardId)
            return true
        } catch {
            Issue.record("Cleanup failed; delete card \(cardId) manually in the Yoto app: \(error)")
            return false
        }
    }
}
