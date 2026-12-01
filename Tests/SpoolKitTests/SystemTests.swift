import Foundation
import Testing
@testable import SpoolKit

@Test func fakeHTTPClientReplaysInOrderAndRecords() async throws {
    let fake = FakeHTTPClient()
    fake.enqueue(status: 200, json: #"{"a":1}"#)
    fake.enqueue(status: 404, body: Data("nope".utf8))
    let url = URL(string: "https://example.com/x")!

    let first = try await fake.send(HTTPRequest(method: "GET", url: url))
    let second = try await fake.send(HTTPRequest(method: "POST", url: url, body: Data("b".utf8)))

    #expect(first.status == 200)
    #expect(String(decoding: first.body, as: UTF8.self) == #"{"a":1}"#)
    #expect(second.status == 404)
    #expect(fake.requests.count == 2)
    #expect(fake.requests[1].method == "POST")
}

@Test func fakeHTTPClientThrowsWhenEmpty() async {
    let fake = FakeHTTPClient()
    let request = HTTPRequest(method: "GET", url: URL(string: "https://example.com")!)
    await #expect(throws: FakeHTTPClient.EmptyQueueError.self) {
        try await fake.send(request)
    }
}

@Test func spoolPathsLayout() {
    let tmp = URL(fileURLWithPath: "/tmp/spool-test", isDirectory: true)
    let paths = SpoolPaths(root: tmp)
    #expect(paths.tokens.lastPathComponent == "tokens.json")
    #expect(paths.config.lastPathComponent == "config.json")
    #expect(paths.temp.lastPathComponent == "tmp")
    #expect(paths.temp.hasDirectoryPath)
    #expect(SpoolPaths.live.root.path.hasSuffix("Library/Application Support/spool"))
}

@Test func fakeProcessRunnerStubsAndRecords() async throws {
    let fake = FakeProcessRunner()
    fake.stub("yt-dlp", matching: { $0.contains("--version") },
              result: ProcessResult(exitCode: 0, stdout: Data("1.0".utf8), stderr: Data()))
    let ok = try await fake.run("yt-dlp", ["--version"])
    #expect(ok.exitCode == 0)
    await #expect(throws: SpoolError.toolMissing("ffmpeg")) {
        try await fake.run("ffmpeg", [])
    }
    #expect(fake.calls.count == 2)
}

@Test func liveProcessRunnerReportsMissingTool() async {
    await #expect(throws: SpoolError.toolMissing("spool-no-such-tool-xyz")) {
        try await LiveProcessRunner().run("spool-no-such-tool-xyz", [])
    }
}
