import Testing
import Foundation
@testable import SpoolKit

private final class MemoryStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: TokenSet?
    var current: TokenSet? { lock.withLock { value } }
    func load() throws -> TokenSet? { lock.withLock { value } }
    func save(_ tokens: TokenSet) throws { lock.withLock { value = tokens } }
    func delete() throws { lock.withLock { value = nil } }
}

private final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    var opened: [URL] { lock.withLock { urls } }
    func append(_ url: URL) { lock.withLock { urls.append(url) } }
}

/// Never routes loopback through a system proxy.
private let loopbackSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    return URLSession(configuration: config)
}()

private func query(_ url: URL, _ name: String) -> String? {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first { $0.name == name }?.value
}

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

/// Fake browser: records the URL, then hits the receiver's callback from a detached task.
private func fakeBrowser(port: UInt16, box: URLBox,
                         callback: @escaping @Sendable (_ state: String) -> String) -> @Sendable (URL) throws -> Void {
    { url in
        box.append(url)
        let state = query(url, "state") ?? ""
        let target = URL(string: "http://127.0.0.1:\(port)/callback?\(callback(state))")!
        Task.detached { _ = try? await loopbackSession.data(from: target) }
    }
}

@Suite struct LoginFlowTests {
    let config = AuthConfig(clientID: "test-client")

    @Test func signsInAndStoresTokens() async throws {
        let http = FakeHTTPClient()
        http.enqueue(status: 200, json: try fixture("token_ok"))
        let store = MemoryStore()
        let manager = TokenManager(config: config, http: http, store: store)
        let receiver = LoopbackReceiver(port: 0)
        let port = try await receiver.start()
        let box = URLBox()

        let flow = LoginFlow(config: config, receiver: receiver, tokens: manager,
                             openURL: fakeBrowser(port: port, box: box) { "code=THE-CODE&state=\($0)" })
        let tokens = try await flow.run()

        #expect(tokens.refreshToken == "new-refresh")
        #expect(store.current == tokens)
        let opened = try #require(box.opened.first)
        #expect(opened.host == "login.yotoplay.com")
        #expect(query(opened, "code_challenge_method") == "S256")
        #expect(query(opened, "client_id") == "test-client")
        let body = String(decoding: try #require(http.requests.first?.body), as: UTF8.self)
        #expect(body.contains("code=THE-CODE"))
        #expect(body.contains("grant_type=authorization_code"))
    }

    @Test func deniedCallbackThrowsAndStoresNothing() async throws {
        let http = FakeHTTPClient()
        let store = MemoryStore()
        let manager = TokenManager(config: config, http: http, store: store)
        let receiver = LoopbackReceiver(port: 0)
        let port = try await receiver.start()
        let box = URLBox()

        let flow = LoginFlow(config: config, receiver: receiver, tokens: manager,
                             openURL: fakeBrowser(port: port, box: box) { "error=access_denied&state=\($0)" })
        await #expect(throws: SpoolError.authDenied("access_denied")) {
            _ = try await flow.run()
        }
        #expect(store.current == nil)
        #expect(http.requests.isEmpty)
    }

    @Test func portInUseSurfacesBeforeBrowserOpens() async throws {
        let first = LoopbackReceiver(port: 0)
        let port = try await first.start()
        let manager = TokenManager(config: config, http: FakeHTTPClient(), store: MemoryStore())
        let box = URLBox()
        let flow = LoginFlow(config: config, receiver: LoopbackReceiver(port: port), tokens: manager,
                             openURL: { box.append($0) })
        await #expect(throws: SpoolError.portInUse(port)) {
            _ = try await flow.run()
        }
        #expect(box.opened.isEmpty)
        withExtendedLifetime(first) {}
    }

    @Test func browserOpenFailurePropagates() async throws {
        struct OpenFailed: Error {}
        let manager = TokenManager(config: config, http: FakeHTTPClient(), store: MemoryStore())
        let flow = LoginFlow(config: config, receiver: LoopbackReceiver(port: 0), tokens: manager,
                             openURL: { _ in throw OpenFailed() })
        await #expect(throws: OpenFailed.self) {
            _ = try await flow.run()
        }
    }
}
