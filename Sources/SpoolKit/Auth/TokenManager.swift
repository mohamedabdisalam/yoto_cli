import Foundation

/// Owns the token lifecycle: code exchange, persistence and single-flight refresh.
///
/// Refresh tokens are single-use, so a refreshed `TokenSet` is saved to the store
/// inside the shared refresh task, before any caller can observe the new access token.
public actor TokenManager {
    private let config: AuthConfig
    private let http: any HTTPClient
    private let store: any TokenStore
    private let now: @Sendable () -> Date
    private var refreshTask: Task<TokenSet, Error>?
    /// Bumped by `signOut()` and `exchange()`. A refresh started under an older
    /// generation must not write its result over what they stored.
    private var generation = 0
    /// Callers currently awaiting `refreshTask`. Lets tests release a gated HTTP
    /// fake only once every concurrent caller has joined.
    private(set) var refreshWaiters = 0

    /// Thrown inside a refresh whose generation was superseded; never escapes the actor.
    private struct Superseded: Error {}

    public init(config: AuthConfig, http: any HTTPClient, store: any TokenStore,
                now: @Sendable @escaping () -> Date = Date.init) {
        self.config = config
        self.http = http
        self.store = store
        self.now = now
    }

    public func exchange(code: String, pkce: PKCE) async throws -> TokenSet {
        let tokens = try await requestTokens([
            ("grant_type", "authorization_code"),
            ("client_id", config.clientID),
            ("code_verifier", pkce.verifier),
            ("code", code),
            ("redirect_uri", AuthConfig.redirectURI),
        ], grant: .authorizationCode)
        supersedeRefresh()
        try store.save(tokens)
        return tokens
    }

    public func validAccessToken() async throws -> String {
        while true {
            let task: Task<TokenSet, Error>
            if let inFlight = refreshTask {
                task = inFlight
            } else {
                guard let current = try store.load() else { throw SpoolError.notSignedIn }
                if !current.isExpired(now: now()) { return current.accessToken }
                // The task inherits actor isolation, so it cannot start before `refreshTask` is set.
                let gen = generation
                task = Task { try await self.refresh(current, generation: gen) }
                refreshTask = task
            }
            refreshWaiters += 1
            defer { refreshWaiters -= 1 }
            do {
                return try await task.value.accessToken
            } catch is Superseded {
                continue // sign-out or a new sign-in happened meanwhile; re-read the store
            }
        }
    }

    public func signOut() throws {
        supersedeRefresh()
        try store.delete()
    }

    public func status() throws -> TokenSet? {
        try store.load()
    }

    private func supersedeRefresh() {
        generation += 1
        refreshTask = nil
    }

    /// Runs as the body of `refreshTask`; clears the slot on the actor before completing.
    private func refresh(_ current: TokenSet, generation gen: Int) async throws -> TokenSet {
        defer { if generation == gen { refreshTask = nil } }
        let tokens = try await requestTokens([
            ("grant_type", "refresh_token"),
            ("client_id", config.clientID),
            ("refresh_token", current.refreshToken),
        ], grant: .refresh(current.refreshToken))
        guard generation == gen else { throw Superseded() }
        try store.save(tokens)
        return tokens
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double?
    }

    private struct ErrorResponse: Decodable {
        let error: String
    }

    private enum Grant {
        case authorizationCode
        /// Carries the current refresh token, kept if the response omits a new one.
        case refresh(String)
    }

    private func requestTokens(_ fields: [(String, String)], grant: Grant) async throws -> TokenSet {
        let request = HTTPRequest(
            method: "POST",
            url: AuthConfig.tokenURL,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(Self.formEncode(fields).utf8)
        )
        let response = try await http.send(request)
        guard (200..<300).contains(response.status) else {
            let summary = HTTPErrorBody.summary(response.body)
            switch grant {
            case .authorizationCode:
                // A bad or expired code, or a redirect/PKCE mismatch: the sign-in failed, nothing expired.
                throw SpoolError.authExchangeFailed(summary.isEmpty ? "HTTP \(response.status)" : summary)
            case .refresh:
                if [400, 401, 403].contains(response.status),
                   let err = try? JSONDecoder().decode(ErrorResponse.self, from: response.body),
                   err.error == "invalid_grant" {
                    throw SpoolError.sessionExpired
                }
                throw SpoolError.http(status: response.status, body: summary)
            }
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: response.body)
        let fallbackRefreshToken: String? = if case .refresh(let current) = grant { current } else { nil }
        guard let refreshToken = decoded.refresh_token ?? fallbackRefreshToken else {
            throw SpoolError.missingRefreshToken
        }
        return try TokenSet(accessToken: decoded.access_token, refreshToken: refreshToken,
                            expiresIn: decoded.expires_in, now: now())
    }

    /// RFC 3986 unreserved characters pass through; everything else is percent-encoded.
    private static let formAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func formEncode(_ fields: [(String, String)]) -> String {
        fields.map { key, value in
            "\(key.addingPercentEncoding(withAllowedCharacters: formAllowed)!)="
                + value.addingPercentEncoding(withAllowedCharacters: formAllowed)!
        }.joined(separator: "&")
    }
}
