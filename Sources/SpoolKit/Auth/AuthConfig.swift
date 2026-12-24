import Foundation

public struct AuthConfig: Sendable {
    public let clientID: String

    public init(clientID: String) {
        self.clientID = clientID
    }

    public static let authorizeURL = URL(string: "https://login.yotoplay.com/authorize")!
    public static let tokenURL = URL(string: "https://login.yotoplay.com/oauth/token")!
    public static let audience = "https://api.yotoplay.com"
    public static let scope = "user:content:view user:content:manage family:library:view offline_access"
    public static let redirectURI = "http://127.0.0.1:8787/callback"
    public static let port: UInt16 = 8787

    public func authorizeURL(pkce: PKCE, state: String) -> URL {
        var components = URLComponents(url: Self.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "audience", value: Self.audience),
            URLQueryItem(name: "scope", value: Self.scope),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    public static func randomState() -> String {
        secureRandomBytes(count: 32).base64URLEncodedString()
    }
}
