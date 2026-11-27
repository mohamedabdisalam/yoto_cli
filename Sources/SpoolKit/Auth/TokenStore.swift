import Foundation
import Security

public protocol TokenStore: Sendable {
    func load() throws -> TokenSet?
    func save(_ tokens: TokenSet) throws
    func delete() throws
}

enum AtomicFile {
    /// Writes `data` to `url` atomically with mode 0600, creating the parent directory with 0700.
    static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let handle = try FileHandle(forWritingTo: tmp)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: url)
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }
}

public struct FileTokenStore: TokenStore {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> TokenSet? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(TokenSet.self, from: Data(contentsOf: url))
    }

    public func save(_ tokens: TokenSet) throws {
        try AtomicFile.write(JSONEncoder().encode(tokens), to: url)
    }

    public func delete() throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let e as CocoaError where e.code == .fileNoSuchFile || e.code == .fileReadNoSuchFile {}
    }
}

public struct KeychainTokenStore: TokenStore {
    private let service: String
    private let account: String

    public init(service: String = "spool", account: String = "yoto-tokens") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func load() throws -> TokenSet? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SpoolError.keychain(status)
        }
        return try JSONDecoder().decode(TokenSet.self, from: data)
    }

    public func save(_ tokens: TokenSet) throws {
        let data = try JSONEncoder().encode(tokens)
        let update = SecItemUpdate(query as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw SpoolError.keychain(update) }
        var add = query
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw SpoolError.keychain(status) }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SpoolError.keychain(status)
        }
    }
}

public struct FallbackTokenStore: TokenStore {
    private let primary: any TokenStore
    private let fallback: any TokenStore

    public init(primary: any TokenStore, fallback: any TokenStore) {
        self.primary = primary
        self.fallback = fallback
    }

    public func load() throws -> TokenSet? {
        do {
            if let tokens = try primary.load() { return tokens }
        } catch {}
        return try fallback.load()
    }

    public func save(_ tokens: TokenSet) throws {
        do {
            try primary.save(tokens)
            try? fallback.delete()
        } catch {
            try? primary.delete()
            try fallback.save(tokens)
        }
    }

    /// Deletes from both stores so logout really logs out; rethrows if either failed.
    public func delete() throws {
        var firstError: Error?
        do { try primary.delete() } catch { firstError = error }
        do { try fallback.delete() } catch { firstError = firstError ?? error }
        if let firstError { throw firstError }
    }
}
