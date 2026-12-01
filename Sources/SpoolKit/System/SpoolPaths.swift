import Foundation

public struct SpoolPaths: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var config: URL { root.appendingPathComponent("config.json") }
    public var tokens: URL { root.appendingPathComponent("tokens.json") }
    public var temp: URL { root.appendingPathComponent("tmp", isDirectory: true) }
    public var backups: URL { root.appendingPathComponent("backups", isDirectory: true) }

    public static let live = SpoolPaths(
        root: FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spool", isDirectory: true)
    )
}
