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
    private var saveCount = 0
    var saves: Int { lock.withLock { saveCount } }
    init(_ initial: TokenSet?, log: EventLog? = nil, failSave: Bool = false) {
        value = initial; self.log = log; self.failSave = failSave
    }
    func load() throws -> TokenSet? { lock.withLock { value } }
    func save(_ tokens: TokenSet) throws {
        log?.append("save")
        if failSave { throw SpoolError.keychain(-1) }
        lock.withLock { value = tokens; saveCount += 1 }
    }
    func delete() throws { lock.withLock { value = nil } }
}

/// Wraps FakeHTTPClient and logs each send.
private struct LoggingHTTPClient: HTTPClient {
    let inner: FakeHTTPClient
    let log: EventLog
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        log.append("http")
        return try await inner.send(request)
    }
}

/// Wraps FakeHTTPClient. The first `blocking` sends take their response from `inner`
/// immediately (so queue order is send order) but are held until `release()`.
private final class GatedHTTPClient: HTTPClient, @unchecked Sendable {
    let inner: FakeHTTPClient
    private let lock = NSLock()
    private var blocking: Int
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var heldCount = 0

    init(inner: FakeHTTPClient, blocking: Int = 1) { self.inner = inner; self.blocking = blocking }

    var held: Int { lock.withLock { heldCount } }

    func release() {
        let conts = lock.withLock { released = true; defer { waiting = [] }; return waiting }
        conts.forEach { $0.resume() }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let response = try await inner.send(request)
        let mustWait = lock.withLock {
            guard blocking > 0, !released else { return false }
            blocking -= 1
            return true
        }
        if mustWait {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let resumeNow = lock.withLock {
                    heldCount += 1
                    if released { return true }
                    waiting.append(c)
                    return false
                }
                if resumeNow { c.resume() }
            }
        }
        return response
    }
}

private func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
    while await !condition() { try await Task.sleep(for: .milliseconds(1)) }
}

/// Starts `count` concurrent callers, releases the gate once all have joined the refresh, collects results.
private func runGated(_ m: TokenManager, gate: GatedHTTPClient,
                      count: Int) async throws -> [Result<String, Error>] {
    try await withThrowingTaskGroup(of: Result<String, Error>.self) { group in
        for _ in 0..<count {
            group.addTask {
                do { return .success(try await m.validAccessToken()) } catch { return .failure(error) }
            }
        }
        try await waitUntil { await m.refreshWaiters == count }
        gate.release()
        var results: [Result<String, Error>] = []
        for try await r in group { results.append(r) }
        return results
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
        let gate = GatedHTTPClient(inner: fake)
        let results = try await runGated(manager(http: gate, store: store), gate: gate, count: 10)
        #expect(fake.requests.count == 1)
        #expect(try results.map { try $0.get() } == Array(repeating: fixtureAccessToken, count: 10))
        #expect(store.saves == 1)
    }

    @Test func savesBeforeReturning() async throws {
        let log = EventLog()
        let fake = FakeHTTPClient()
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let m = manager(http: LoggingHTTPClient(inner: fake, log: log),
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
        let gate = GatedHTTPClient(inner: fake)
        let results = try await runGated(manager(http: gate, store: store), gate: gate, count: 5)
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
        await #expect(throws: SpoolError.http(status: 500, body: "server_error")) {
            try await m.validAccessToken()
        }
        #expect(try store.load() == expired)
    }

    @Test(arguments: [400, 401, 403])
    func exchangeInvalidGrantIsSignInFailureNotExpiry(status: Int) async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: status, json: #"{"error": "invalid_grant", "error_description": "Invalid authorization code."}"#)
        let store = RecordingStore(nil)
        await #expect(throws: SpoolError.authExchangeFailed("Invalid authorization code.")) {
            try await manager(http: http, store: store).exchange(code: "c", pkce: PKCE(verifier: "v"))
        }
        #expect(try store.load() == nil)
    }

    @Test func exchangeFailureFallsBackToErrorThenBody() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 400, json: #"{"error": "invalid_grant"}"#)
        http.enqueue(status: 502, body: Data("<html>\n<b>Bad gateway</b>\n</html>".utf8))
        let m = manager(http: http, store: RecordingStore(nil))
        await #expect(throws: SpoolError.authExchangeFailed("invalid_grant")) {
            try await m.exchange(code: "c", pkce: PKCE(verifier: "v"))
        }
        await #expect(throws: SpoolError.authExchangeFailed("<html> <b>Bad gateway</b> </html>")) {
            try await m.exchange(code: "c", pkce: PKCE(verifier: "v"))
        }
        #expect(SpoolError.authExchangeFailed("nope").description == "Yoto rejected the sign-in: nope")
    }

    @Test func opaqueAccessTokenUsesExpiresIn() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: #"{"access_token": "opaque", "refresh_token": "r", "expires_in": 3600}"#)
        let tokens = try await manager(http: http, store: RecordingStore(nil)).exchange(code: "c", pkce: PKCE(verifier: "v"))
        #expect(tokens.expiresAt == now.addingTimeInterval(3600))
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
        let gate = GatedHTTPClient(inner: fake)
        let m = manager(http: gate, store: RecordingStore(expired, failSave: true))
        let results = try await runGated(m, gate: gate, count: 3)
        for r in results {
            #expect(throws: SpoolError.keychain(-1)) { try r.get() }
        }
    }

    @Test func signOutDuringRefreshStaysSignedOut() async throws {
        let fake = FakeHTTPClient()
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let store = RecordingStore(expired)
        let gate = GatedHTTPClient(inner: fake)
        let m = manager(http: gate, store: store)
        let caller = Task { try await m.validAccessToken() }
        try await waitUntil { gate.held == 1 }
        try await m.signOut()
        gate.release()
        await #expect(throws: SpoolError.notSignedIn) { try await caller.value }
        #expect(try await m.status() == nil)
        #expect(store.saves == 0)
    }

    @Test func exchangeDuringRefreshWins() async throws {
        let stale = jwt(exp: 1_950_000_000)
        let fake = FakeHTTPClient()
        fake.enqueue(status: 200, json: #"{"access_token": "\#(stale)", "refresh_token": "stale-refresh"}"#)
        fake.enqueue(status: 200, json: try fixture("token_ok"))
        let store = RecordingStore(expired)
        let gate = GatedHTTPClient(inner: fake)
        let m = manager(http: gate, store: store)
        let caller = Task { try await m.validAccessToken() }
        try await waitUntil { gate.held == 1 }
        let exchanged = try await m.exchange(code: "c", pkce: PKCE(verifier: "v"))
        gate.release()
        #expect(try await caller.value == fixtureAccessToken)
        #expect(try store.load() == exchanged)
        #expect(exchanged.refreshToken == "new-refresh")
        #expect(store.saves == 1)
        #expect(fake.requests.count == 2)
    }

    @Test func exchangeWithoutRefreshTokenThrowsClearError() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: #"{"access_token": "\#(jwt(exp: 1_900_000_000))"}"#)
        let store = RecordingStore(nil)
        await #expect(throws: SpoolError.missingRefreshToken) {
            try await manager(http: http, store: store).exchange(code: "c", pkce: PKCE(verifier: "v"))
        }
        #expect(try store.load() == nil)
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
