import Testing
import Foundation
@testable import SpoolKit

@Suite struct CallbackTests {
    struct ParserCase: Sendable, CustomTestStringConvertible {
        let line: String
        let expected: Result<String, SpoolError>
        var testDescription: String { line }
    }

    static let parserCases: [ParserCase] = [
        ParserCase(line: "GET /callback?code=XYZ&state=s1 HTTP/1.1", expected: .success("XYZ")),
        ParserCase(
            line: "GET /callback?error=access_denied&error_description=User%20cancelled&state=s1 HTTP/1.1",
            expected: .failure(.authDenied("User cancelled"))
        ),
        ParserCase(line: "GET /callback?error=access_denied&state=s1 HTTP/1.1", expected: .failure(.authDenied("access_denied"))),
        ParserCase(line: "GET /callback?code=XYZ&state=s2 HTTP/1.1", expected: .failure(.authStateMismatch)),
        ParserCase(line: "GET /callback?code=XYZ HTTP/1.1", expected: .failure(.authStateMismatch)),
        ParserCase(line: "GET /callback?state=s1 HTTP/1.1", expected: .failure(.authMissingCode)),
        ParserCase(line: "GET /callback?code=&state=s1 HTTP/1.1", expected: .failure(.authMissingCode)),
        ParserCase(line: "GET /favicon.ico HTTP/1.1", expected: .failure(.authBadCallback)),
        ParserCase(line: "garbage", expected: .failure(.authBadCallback)),
    ]

    @Test(arguments: parserCases)
    func parser(_ c: ParserCase) throws {
        switch c.expected {
        case .success(let code):
            #expect(try CallbackParser.parse(requestLine: c.line, expectedState: "s1") == code)
        case .failure(let error):
            #expect(throws: error) { try CallbackParser.parse(requestLine: c.line, expectedState: "s1") }
        }
    }

    @Test func portInUseDescriptionUsesPort() {
        #expect(SpoolError.portInUse(8787).description == "Port 8787 is in use; close the other program and retry.")
        #expect(SpoolError.portInUse(9001).description == "Port 9001 is in use; close the other program and retry.")
    }

    // MARK: - Receiver (loopback 127.0.0.1 only)

    /// URLSession that never routes loopback through a system proxy.
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

    static func get(_ port: UInt16, _ pathAndQuery: String) async throws -> (status: Int, body: String) {
        let url = URL(string: "http://127.0.0.1:\(port)\(pathAndQuery)")!
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        return (status, String(decoding: data, as: UTF8.self))
    }

    @Test func receiverReturnsCodeFromRealRequest() async throws {
        let receiver = LoopbackReceiver(port: 0)
        let port = try await receiver.start()
        #expect(port != 0)
        async let code = receiver.waitForCode(expectedState: "S", timeout: .seconds(10))
        let (status, body) = try await Self.get(port, "/callback?code=C&state=S")
        #expect(status == 200)
        #expect(body.contains("close this tab"))
        #expect(try await code == "C")
    }

    @Test func receiverIgnoresNonCallbackPaths() async throws {
        let receiver = LoopbackReceiver(port: 0)
        let port = try await receiver.start()
        async let code = receiver.waitForCode(expectedState: "S", timeout: .seconds(10))
        let favicon = try await Self.get(port, "/favicon.ico")
        #expect(favicon.status == 404)
        let callback = try await Self.get(port, "/callback?code=C2&state=S")
        #expect(callback.status == 200)
        #expect(try await code == "C2")
    }

    @Test func receiverShowsFailurePageThenThrows() async throws {
        let receiver = LoopbackReceiver(port: 0)
        let port = try await receiver.start()
        let wait = Task { try await receiver.waitForCode(expectedState: "S", timeout: .seconds(10)) }
        let (status, body) = try await Self.get(port, "/callback?code=C&state=WRONG")
        #expect(status == 200)
        #expect(body.contains("Sign-in failed:"))
        await #expect(throws: SpoolError.authStateMismatch) { try await wait.value }
    }

    @Test func receiverReportsPortInUse() async throws {
        let first = LoopbackReceiver(port: 0)
        let port = try await first.start()
        let second = LoopbackReceiver(port: port)
        await #expect(throws: SpoolError.portInUse(port)) {
            _ = try await second.waitForCode(expectedState: "S", timeout: .seconds(5))
        }
        withExtendedLifetime(first) {}
    }

    @Test func receiverTimesOut() async throws {
        let receiver = LoopbackReceiver(port: 0)
        await #expect(throws: SpoolError.authTimeout) {
            _ = try await receiver.waitForCode(expectedState: "S", timeout: .milliseconds(100))
        }
    }
}
