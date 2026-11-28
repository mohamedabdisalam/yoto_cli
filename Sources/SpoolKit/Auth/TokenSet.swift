import Foundation

public struct TokenSet: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// Reads `exp` from the JWT payload. The signature is not verified.
    public init(accessToken: String, refreshToken: String) throws {
        try self.init(accessToken: accessToken, refreshToken: refreshToken, expiresIn: nil, now: Date())
    }

    /// Prefers the JWT's `exp`; for an opaque token, or one without `exp`, uses `expiresIn`
    /// seconds from `now`. Throws `.badToken` when neither is available.
    public init(accessToken: String, refreshToken: String, expiresIn: TimeInterval?, now: Date) throws {
        let expiresAt: Date
        if let exp = Self.jwtExpiry(accessToken) {
            expiresAt = Date(timeIntervalSince1970: exp)
        } else if let expiresIn {
            expiresAt = now.addingTimeInterval(expiresIn)
        } else {
            throw SpoolError.badToken
        }
        self.init(accessToken: accessToken, refreshToken: refreshToken, expiresAt: expiresAt)
    }

    private static func jwtExpiry(_ token: String) -> Double? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var b64 = parts[1]
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return (obj["exp"] as? NSNumber)?.doubleValue
    }

    public func isExpired(now: Date, leeway: TimeInterval = 60) -> Bool {
        now.addingTimeInterval(leeway) >= expiresAt
    }
}
