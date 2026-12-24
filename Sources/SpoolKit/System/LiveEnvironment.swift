import Foundation

/// The real-world composition of SpoolKit: live paths, HTTP, processes and token storage.
public struct LiveEnvironment: Sendable {
    public var paths: SpoolPaths
    public var http: any HTTPClient
    public var runner: any ProcessRunner
    public var tokenStore: any TokenStore
    /// Resolved at `make` time; `nil` when neither `SPOOL_CLIENT_ID` nor the config file has one.
    public var clientID: String?

    public init(paths: SpoolPaths, http: any HTTPClient, runner: any ProcessRunner,
                tokenStore: any TokenStore, clientID: String?) {
        self.paths = paths
        self.http = http
        self.runner = runner
        self.tokenStore = tokenStore
        self.clientID = clientID
    }

    public static func make(environment: [String: String] = ProcessInfo.processInfo.environment,
                            paths: SpoolPaths = .live) -> LiveEnvironment {
        LiveEnvironment(
            paths: paths,
            http: URLSessionHTTPClient(),
            runner: LiveProcessRunner(),
            tokenStore: FallbackTokenStore(primary: KeychainTokenStore(),
                                           fallback: FileTokenStore(url: paths.tokens)),
            clientID: try? ClientIDResolver.resolve(environment: environment, configURL: paths.config)
        )
    }

    public func tokenManager() throws -> TokenManager {
        guard let clientID else { throw SpoolError.missingClientID }
        return TokenManager(config: AuthConfig(clientID: clientID), http: http, store: tokenStore)
    }

    public func yotoClient() throws -> YotoClient {
        YotoClient(http: http, tokens: try tokenManager())
    }

    /// Builds the Yoto client only for a real run, so `--dry-run` works without a client ID.
    public func addPipeline() -> AddPipeline {
        AddPipeline(downloader: YouTubeDownloader(runner: runner), http: http, tempRoot: paths.temp, backupRoot: paths.backups,
                    yoto: { try yotoClient() })
    }
}
