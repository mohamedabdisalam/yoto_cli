import Testing
import Foundation
@testable import SpoolKit

@Suite struct LiveEnvironmentTests {
    private func tempPaths() -> SpoolPaths {
        SpoolPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("spool-env-\(UUID().uuidString)", isDirectory: true))
    }

    @Test func missingClientIDMakesAuthenticatedPiecesThrow() throws {
        let env = LiveEnvironment.make(environment: [:], paths: tempPaths())
        #expect(env.clientID == nil)
        #expect(throws: SpoolError.missingClientID) { _ = try env.tokenManager() }
        #expect(throws: SpoolError.missingClientID) { _ = try env.yotoClient() }
    }

    @Test func dryRunWorksWithoutClientID() async throws {
        let paths = tempPaths()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let runner = FakeProcessRunner()
        runner.stub("yt-dlp", matching: { $0.first == "--dump-single-json" }, result: ProcessResult(
            exitCode: 0, stdout: Data(#"{"id": "aaa", "title": "First", "duration": 60.0}"#.utf8)))
        let env = LiveEnvironment(paths: paths, http: FakeHTTPClient(), runner: runner,
                                  tokenStore: FileTokenStore(url: paths.tokens), clientID: nil)
        let url = "https://www.youtube.com/watch?v=aaa"

        var last: PipelineEvent?
        for try await event in env.addPipeline().run(AddOptions(urls: [url], title: "T", dryRun: true)) {
            last = event
        }
        guard case .dryRunPlan(_, let videos) = last else {
            Issue.record("expected a dry-run plan, got \(String(describing: last))")
            return
        }
        #expect(videos.map(\.title) == ["First"])

        await #expect(throws: SpoolError.missingClientID) {
            for try await _ in env.addPipeline().run(AddOptions(urls: [url], title: "T", dryRun: false)) {}
        }
    }

    @Test func resolvesClientIDFromEnvironmentThenConfig() throws {
        let paths = tempPaths()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let fromEnv = LiveEnvironment.make(environment: ["SPOOL_CLIENT_ID": "env-id"], paths: paths)
        #expect(fromEnv.clientID == "env-id")
        _ = try fromEnv.tokenManager()

        try ClientIDResolver.save("file-id", configURL: paths.config)
        let fromFile = LiveEnvironment.make(environment: [:], paths: paths)
        #expect(fromFile.clientID == "file-id")
        #expect(fromFile.paths.root == paths.root)
    }
}
