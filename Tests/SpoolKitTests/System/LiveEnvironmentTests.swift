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
        #expect(throws: SpoolError.missingClientID) { _ = try env.addPipeline() }
    }

    @Test func resolvesClientIDFromEnvironmentThenConfig() throws {
        let paths = tempPaths()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let fromEnv = LiveEnvironment.make(environment: ["SPOOL_CLIENT_ID": "env-id"], paths: paths)
        #expect(fromEnv.clientID == "env-id")
        _ = try fromEnv.tokenManager()
        _ = try fromEnv.addPipeline()

        try ClientIDResolver.save("file-id", configURL: paths.config)
        let fromFile = LiveEnvironment.make(environment: [:], paths: paths)
        #expect(fromFile.clientID == "file-id")
        #expect(fromFile.paths.root == paths.root)
    }
}
