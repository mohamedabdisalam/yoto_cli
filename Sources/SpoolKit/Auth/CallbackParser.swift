import Foundation

/// Parses the HTTP request line of the OAuth redirect to `/callback`.
public enum CallbackParser {
    /// Returns the authorization `code` from a request line such as
    /// `GET /callback?code=XYZ&state=s1 HTTP/1.1`.
    public static func parse(requestLine: String, expectedState: String) throws -> String {
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2,
              let components = URLComponents(string: String(parts[1])),
              components.path == "/callback"
        else {
            throw SpoolError.authBadCallback
        }

        var items: [String: String] = [:]
        for item in components.queryItems ?? [] where items[item.name] == nil {
            items[item.name] = item.value ?? ""
        }

        if let error = items["error"] {
            let description = items["error_description"].flatMap { $0.isEmpty ? nil : $0 }
            throw SpoolError.authDenied(description ?? error)
        }
        guard items["state"] == expectedState else {
            throw SpoolError.authStateMismatch
        }
        guard let code = items["code"], !code.isEmpty else {
            throw SpoolError.authMissingCode
        }
        return code
    }
}
