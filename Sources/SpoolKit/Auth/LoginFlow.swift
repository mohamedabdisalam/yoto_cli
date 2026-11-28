import Foundation

/// Browser sign-in: listen on loopback, open the authorize page, wait for the redirect, exchange the code.
public struct LoginFlow: Sendable {
    private let config: AuthConfig
    private let receiver: LoopbackReceiver
    private let tokens: TokenManager
    private let openURL: @Sendable (URL) throws -> Void
    private let timeout: Duration

    public init(config: AuthConfig, receiver: LoopbackReceiver, tokens: TokenManager,
                openURL: @escaping @Sendable (URL) throws -> Void, timeout: Duration = .seconds(300)) {
        self.config = config
        self.receiver = receiver
        self.tokens = tokens
        self.openURL = openURL
        self.timeout = timeout
    }

    /// Binds the receiver before opening the browser, so `.portInUse` surfaces first.
    public func run() async throws -> TokenSet {
        _ = try await receiver.start()
        let pkce = PKCE.generate()
        let state = AuthConfig.randomState()
        try openURL(config.authorizeURL(pkce: pkce, state: state))
        let code = try await receiver.waitForCode(expectedState: state, timeout: timeout)
        return try await tokens.exchange(code: code, pkce: pkce)
    }
}
