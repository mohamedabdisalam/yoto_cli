import Testing
import Foundation
@testable import SpoolKit

private func b64url(_ s: String) -> String {
    Data(s.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func jwt(exp: Int) -> String {
    "\(b64url(#"{"alg":"RS256","typ":"JWT"}"#)).\(b64url("{\"exp\":\(exp)}")).c2ln"
}

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

/// Decodes an application/x-www-form-urlencoded body.
private func form(_ request: HTTPRequest) throws -> [String: String] {
    let body = try #require(request.body.flatMap { String(data: $0, encoding: .utf8) })
    var out: [String: String] = [:]
    for pair in body.split(separator: "&") {
        let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let key = try #require(String(kv[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding)
        let value = try #require(String(kv[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding)
        out[key] = value
    }
    return out
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var events: [String] { lock.withLock { items } }
    func append(_ e: String) { lock.withLock { items.append(e) } }
}

private final class RecordingStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: TokenSet?
    private let log: EventLog?
    private let failSave: Bool
    private(set) var saves = 0
    init(_ initial: TokenSet?, log: EventLog? = nil, failSave: Bool = false) {
        value = initial; self.log = log; self.failSave = failSave
    }
    func load() throws -> TokenSet? { lock.withLock { value } }
    func save(_ tokens: TokenSet) throws {
        log?.append("save")
        if failSave { throw SpoolError.keychain(-1) }
        lock.withLock { value = tokens; saves += 1 }
    }
    func delete() throws { lock.withLock { value = nil } }
}

/// Wraps FakeHTTPClient: logs each send and delays the response so concurrent callers overlap.
private struct SlowHTTPClient: HTTPClient {
    let inner: FakeHTTPClient
    var log: EventLog? = nil
    var delay: Duration = .milliseconds(100)
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        log?.append("http")
        try await Task.sleep(for: delay)
        return try await inner.send(request)
    }
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let config = AuthConfig(clientID: "test-client")
private let expired = TokenSet(accessToken: jwt(exp: 1_700_000_000), refreshToken: "old-refresh",
                               expiresAt: Date(timeIntervalSince1970: 1_700_000_000))
private let fresh = TokenSet(accessToken: jwt(exp: 1_900_000_000), refreshToken: "old-refresh",
                             expiresAt: Date(timeIntervalSince1970: 1_900_000_000))
private let fixtureAccessToken = "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjE5MDAwMDAwMDB9.c2ln"

private func manager(http: any HTTPClient, store: any TokenStore) -> TokenManager {
    TokenManager(config: config, http: http, store: store, now: { now })
}

private func runConcurrently(_ m: TokenManager, count: Int) async -> [Result<String, Error>] {
    await withTaskGroup(of: Result<String, Error>.self) { group in
        for _ in 0..<count {
            group.addTask {
                do { return .success(try await m.validAccessToken()) } catch { return .failure(error) }
            }
        }
        var results: [Result<String, Error>] = []
        for await r in group { results.append(r) }
        return results
    }
}

@Suite struct TokenManagerTests {
    @Test func exchangeSendsFormAndSaves() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("token_ok"))
        let store = RecordingStore(nil)
        let pkce = PKCE(verifier: "verifier+/=&x")
        let tokens = try await manager(http: http, store: store).exchange(code: "co de&=+", pkce: pkce)

        let request = try #require(http.requests.first)
        #expect(http.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.url == AuthConfig.tokenURL)
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(try form(request) == [
            "grant_type": "authorization_code",
            "client_id": "test-client",
            "code_verifier": "verifier+/=&x",
            "code": "co de&=+",
            "redirect_uri": "http://127.0.0.1:8787/callback",
        ])
        let raw = try #require(request.body.flatMap { String(data: $0, encoding: .utf8) })
        #expect(raw.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A8787%2Fcallback"))
        #expect(tokens.accessToken == fixtureAccessToken)
        #expect(tokens.refreshToken == "new-refresh")
        #expect(tokens.expiresAt == Date(timeIntervalSince1970: 1_900_000_000))
        #expect(try store.load() == tokens)
    }

    @Test func validTokenSkipsRefresh() async throws {
        let http = FakeHTTPClient()
        let token = try await manager(http: http, store: RecordingStore(fresh)).validAccessToken()
        #expect(token == fresh.accessToken)
        #expect(http.requests.isEmpty)
    }

    @Test func refreshSendsFormAndSaves() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("token_ok"))
        let store = RecordingStore(expired)
        let token = try await manager(http: http, store: store).validAccessToken()
        let request = try #require(http.requests.first)
        #expect(request.url == AuthConfig.tokenURL)
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(try form(request) == [
            "grant_type": "refresh_token",
            "client_id": "test-client",
            "refresh_token": "old-refresh",
        ])
        #expect(token == fixtureAccessToken)
        #expect(try store.load()?.refreshToken == "new-refresh")
    }

    @Test func refreshKeepsOldRefreshTokenWhenOmitted() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: #"{"access_token": "\#(jwt(exp: 1_900_000_000))"}"#)
        let store = RecordingStore(expired)
        _ = try await manager(http: http, store: store).validAccessToken()
        #expect(try store.load()?.refreshToken == "old-refresh")
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        let fake = FakeHTTPClient()
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let store = RecordingStore(expired)
        let m = manager(http: SlowHTTPClient(inner: fake), store: store)
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<10 { group.addTask { try await m.validAccessToken() } }
            var out: [String] = []
            for try await t in group { out.append(t) }
            return out
        }
        #expect(fake.requests.count == 1)
        #expect(tokens.count == 10)
        #expect(tokens.allSatisfy { $0 == fixtureAccessToken })
        #expect(store.saves == 1)
    }

    @Test func savesBeforeReturning() async throws {
        let log = EventLog()
        let fake = FakeHTTPClient()
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let m = manager(http: SlowHTTPClient(inner: fake, log: log, delay: .milliseconds(1)),
                        store: RecordingStore(expired, log: log))
        _ = try await m.validAccessToken()
        log.append("resumed")
        #expect(log.events == ["http", "save", "resumed"])
    }

    @Test(arguments: [400, 401, 403])
    func invalidGrantMapsToSessionExpired(status: Int) async throws {
        let fake = FakeHTTPClient()
        fake.enqueue(status: status, json: try fixture("token_invalid_grant"))
        let store = RecordingStore(expired)
        let m = manager(http: SlowHTTPClient(inner: fake), store: store)
        let results = await runConcurrently(m, count: 5)
        #expect(fake.requests.count == 1)
        for r in results {
            #expect(throws: SpoolError.sessionExpired) { try r.get() }
        }
        #expect(try store.load() == expired)
        #expect(store.saves == 0)
    }

    @Test func otherErrorsMapToHTTP() async throws {
        let fake = FakeHTTPClient()
        fake.enqueue(status: 500, json: #"{"error":"server_error"}"#)
        let store = RecordingStore(expired)
        let m = manager(http: fake, store: store)
        await #expect(throws: SpoolError.http(status: 500, body: #"{"error":"server_error"}"#)) {
            try await m.validAccessToken()
        }
        #expect(try store.load() == expired)
    }

    @Test func failedRefreshClearsSlotSoRetryWorks() async throws {
        let fake = FakeHTTPClient()
        fake.enqueue(status: 503, body: Data("busy".utf8))
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let m = manager(http: fake, store: RecordingStore(expired))
        await #expect(throws: SpoolError.http(status: 503, body: "busy")) { try await m.validAccessToken() }
        #expect(try await m.validAccessToken() == fixtureAccessToken)
        #expect(fake.requests.count == 2)
    }

    @Test func saveFailureIsSurfacedNotUnsavedToken() async throws {
        let fake = FakeHTTPClient()
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let m = manager(http: SlowHTTPClient(inner: fake), store: RecordingStore(expired, failSave: true))
        let results = await runConcurrently(m, count: 3)
        for r in results {
            #expect(throws: SpoolError.keychain(-1)) { try r.get() }
        }
    }

    @Test func noStoredTokens() async throws {
        let http = FakeHTTPClient()
        let m = manager(http: http, store: RecordingStore(nil))
        await #expect(throws: SpoolError.notSignedIn) { try await m.validAccessToken() }
        #expect(http.requests.isEmpty)
    }

    @Test func statusAndSignOut() async throws {
        let store = RecordingStore(fresh)
        let m = manager(http: FakeHTTPClient(), store: store)
        #expect(try await m.status() == fresh)
        try await m.signOut()
        #expect(try await m.status() == nil)
        #expect(try store.load() == nil)
    }

    @Test func sessionExpiredDescription() {
        #expect(SpoolError.sessionExpired.description == "Session expired, run `spool auth login`.")
    }
}
