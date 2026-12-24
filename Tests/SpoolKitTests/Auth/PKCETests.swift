import Testing
import Foundation
@testable import SpoolKit

@Suite struct PKCETests {
    @Test func rfc7636Vector() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func generatedVerifierIsValid() {
        let a = PKCE.generate()
        let b = PKCE.generate()
        #expect((43...128).contains(a.verifier.count))
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        #expect(a.verifier.unicodeScalars.allSatisfy { allowed.contains($0) })
        #expect(a.verifier != b.verifier)
    }

    @Test func authorizeURLHasAllParams() throws {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let url = AuthConfig(clientID: "test-client").authorizeURL(pkce: pkce, state: "abc")
        let comps = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(comps.host == "login.yotoplay.com")
        #expect(comps.path == "/authorize")
        var items: [String: String] = [:]
        for i in comps.queryItems ?? [] { items[i.name] = i.value }
        #expect(items == [
            "audience": "https://api.yotoplay.com",
            "scope": "user:content:view user:content:manage family:library:view offline_access",
            "response_type": "code",
            "client_id": "test-client",
            "code_challenge": pkce.challenge,
            "code_challenge_method": "S256",
            "redirect_uri": "http://127.0.0.1:8787/callback",
            "state": "abc",
        ])
        #expect(comps.queryItems?.count == 8)
    }

    @Test func randomStateIsBase64URL() {
        let s = AuthConfig.randomState()
        #expect(s.count == 43)
        #expect(s != AuthConfig.randomState())
    }
}
