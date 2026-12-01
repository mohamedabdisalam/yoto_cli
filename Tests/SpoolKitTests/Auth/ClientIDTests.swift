import Testing
import Foundation
@testable import SpoolKit

@Suite struct ClientIDTests {
    private func configURL() -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (dir, dir.appendingPathComponent("spool/config.json"))
    }

    @Test func envWinsOverFile() throws {
        let (dir, url) = configURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        try ClientIDResolver.save("file-client", configURL: url)
        #expect(try ClientIDResolver.resolve(environment: ["SPOOL_CLIENT_ID": "test-client"], configURL: url) == "test-client")
    }

    @Test func fileUsedWhenEnvMissingOrEmpty() throws {
        let (dir, url) = configURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        try ClientIDResolver.save("test-client", configURL: url)
        #expect(try ClientIDResolver.resolve(environment: [:], configURL: url) == "test-client")
        #expect(try ClientIDResolver.resolve(environment: ["SPOOL_CLIENT_ID": ""], configURL: url) == "test-client")
    }

    @Test func neitherThrowsMissingClientID() {
        let (dir, url) = configURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: SpoolError.missingClientID) { try ClientIDResolver.resolve(environment: [:], configURL: url) }
    }

    @Test func saveCreatesPrivateFileAndDir() throws {
        let (dir, url) = configURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        try ClientIDResolver.save("test-client", configURL: url)
        let f = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(f[.posixPermissions] as? Int == 0o600)
        let d = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)
        #expect(d[.posixPermissions] as? Int == 0o700)
        #expect(try ClientIDResolver.resolve(environment: [:], configURL: url) == "test-client")
    }
}
