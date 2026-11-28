import Testing
import Foundation
@testable import SpoolKit

private func b64url(_ s: String) -> String {
    Data(s.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func jwt(_ payload: String) -> String { "h.\(b64url(payload)).sig" }

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private struct ThrowingStore: TokenStore {
    func load() throws -> TokenSet? { throw SpoolError.keychain(-1) }
    func save(_ tokens: TokenSet) throws { throw SpoolError.keychain(-1) }
    func delete() throws { throw SpoolError.keychain(-1) }
}

private final class SaveFailingStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: TokenSet?
    init(_ initial: TokenSet?) { value = initial }
    func load() throws -> TokenSet? { lock.withLock { value } }
    func save(_ tokens: TokenSet) throws { throw SpoolError.keychain(-1) }
    func delete() throws { lock.withLock { value = nil } }
}

private final class MemoryStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: TokenSet?
    var saves = 0
    func load() throws -> TokenSet? { lock.withLock { value } }
    func save(_ tokens: TokenSet) throws { lock.withLock { value = tokens; saves += 1 } }
    func delete() throws { lock.withLock { value = nil } }
}

private let sample = TokenSet(accessToken: "a", refreshToken: "r",
                              expiresAt: Date(timeIntervalSince1970: 1900000000))

@Suite struct TokenStoreTests {
    @Test func tokenSetReadsJWTExp() throws {
        let t = try TokenSet(accessToken: jwt(#"{"exp":1900000000}"#), refreshToken: "r")
        #expect(t.expiresAt == Date(timeIntervalSince1970: 1900000000))
        #expect(throws: SpoolError.badToken) { try TokenSet(accessToken: "garbage", refreshToken: "r") }
    }

    @Test func tokenSetAcceptsUnpaddedAndFloatExp() throws {
        let t = try TokenSet(accessToken: jwt(#"{"exp":1900000000.5}"#), refreshToken: "r")
        #expect(t.expiresAt == Date(timeIntervalSince1970: 1900000000.5))
        #expect(throws: SpoolError.badToken) { try TokenSet(accessToken: jwt("{}"), refreshToken: "r") }
    }

    @Test func tokenSetFallsBackToExpiresIn() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let opaque = try TokenSet(accessToken: "opaque", refreshToken: "r", expiresIn: 3600, now: now)
        #expect(opaque.expiresAt == now.addingTimeInterval(3600))
        #expect(throws: SpoolError.badToken) {
            try TokenSet(accessToken: "opaque", refreshToken: "r", expiresIn: nil, now: now)
        }
        let both = try TokenSet(accessToken: jwt(#"{"exp":1900000000}"#), refreshToken: "r", expiresIn: 3600, now: now)
        #expect(both.expiresAt == Date(timeIntervalSince1970: 1900000000))
        let noExp = try TokenSet(accessToken: jwt("{}"), refreshToken: "r", expiresIn: 60, now: now)
        #expect(noExp.expiresAt == now.addingTimeInterval(60))
    }

    @Test func isExpiredHonoursLeeway() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(TokenSet(accessToken: "a", refreshToken: "r", expiresAt: now.addingTimeInterval(30)).isExpired(now: now))
        #expect(!TokenSet(accessToken: "a", refreshToken: "r", expiresAt: now.addingTimeInterval(120)).isExpired(now: now))
    }

    @Test func fileStoreRoundTripsAndIs0600() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("sub/tokens.json")
        let store = FileTokenStore(url: url)
        #expect(try store.load() == nil)
        try store.save(sample)
        #expect(try store.load() == sample)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)
        #expect(dirAttrs[.posixPermissions] as? Int == 0o700)
        let updated = TokenSet(accessToken: "a2", refreshToken: "r2", expiresAt: sample.expiresAt)
        try store.save(updated)
        #expect(try store.load() == updated)
        let attrs2 = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attrs2[.posixPermissions] as? Int == 0o600)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(leftovers == ["tokens.json"])
        try store.delete()
        #expect(try store.load() == nil)
        try store.delete()
    }

    @Test func fallbackStoreUsesFallbackWhenPrimaryThrows() throws {
        let fallback = MemoryStore()
        let store = FallbackTokenStore(primary: ThrowingStore(), fallback: fallback)
        try store.save(sample)
        #expect(try store.load() == sample)
        #expect(fallback.saves == 1)
    }

    @Test func fallbackStorePrefersPrimaryAndSkipsFallbackWrite() throws {
        let primary = MemoryStore(), fallback = MemoryStore()
        let store = FallbackTokenStore(primary: primary, fallback: fallback)
        try store.save(sample)
        #expect(try store.load() == sample)
        #expect(fallback.saves == 0)
    }

    @Test func fallbackStoreLoadsFallbackWhenPrimaryEmpty() throws {
        let primary = MemoryStore(), fallback = MemoryStore()
        try fallback.save(sample)
        #expect(try FallbackTokenStore(primary: primary, fallback: fallback).load() == sample)
    }

    @Test func fallbackDeleteClearsBoth() throws {
        let primary = MemoryStore(), fallback = MemoryStore()
        try primary.save(sample); try fallback.save(sample)
        try FallbackTokenStore(primary: primary, fallback: fallback).delete()
        #expect(try primary.load() == nil)
        #expect(try fallback.load() == nil)
    }

    @Test func failedPrimarySaveLeavesOnlyNewTokensVisible() throws {
        let old = TokenSet(accessToken: "old", refreshToken: "old", expiresAt: sample.expiresAt)
        let primary = SaveFailingStore(old)
        let fallback = MemoryStore()
        let store = FallbackTokenStore(primary: primary, fallback: fallback)
        try store.save(sample)
        #expect(try store.load() == sample)
        #expect(try primary.load() == nil)
    }

    @Test func primarySaveSuccessClearsFallback() throws {
        let primary = MemoryStore(), fallback = MemoryStore()
        try fallback.save(TokenSet(accessToken: "old", refreshToken: "old", expiresAt: sample.expiresAt))
        try FallbackTokenStore(primary: primary, fallback: fallback).save(sample)
        #expect(try fallback.load() == nil)
        #expect(try primary.load() == sample)
    }
}
