import Foundation
import Testing
@testable import SpoolKit

@Suite struct HTTPErrorBodyTests {
    private func summary(_ s: String) -> String { HTTPErrorBody.summary(Data(s.utf8)) }

    @Test func flatJSONPrefersDescriptionThenMessageThenError() {
        #expect(summary(#"{"error": "invalid_grant", "error_description": "Bad code."}"#) == "Bad code.")
        #expect(summary(#"{"error": "x", "message": "Not allowed"}"#) == "Not allowed")
        #expect(summary(#"{"error": "server_error"}"#) == "server_error")
    }

    @Test func nestedYotoErrorUsesMessageThenCode() {
        #expect(summary(#"{"error": {"code": "NOT_FOUND", "message": "Card not found"}}"#) == "Card not found")
        #expect(summary(#"{"error": {"code": "NOT_FOUND"}}"#) == "NOT_FOUND")
    }

    @Test func plainTextBecomesOneLine() {
        #expect(summary("busy") == "busy")
        #expect(summary("  line one\n\n  line two\t ") == "line one line two")
        #expect(summary("") == "")
    }

    @Test func htmlIsTruncated() {
        let html = "<html>\n<body>" + String(repeating: "x", count: 500) + "</body></html>"
        let s = summary(html)
        #expect(s.count == 201)
        #expect(s.hasSuffix("…"))
        #expect(!s.contains("\n"))
        #expect(s.hasPrefix("<html> <body>xxx"))
    }

    @Test func s3XMLIsTruncatedSoCredentialsAreDropped() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Error><Code>SignatureDoesNotMatch</Code><Message>The request signature we calculated does not match \
        the signature you provided. Check your key and signing method.</Message>\
        <AWSAccessKeyId>AKIAEXAMPLE</AWSAccessKeyId><StringToSign>AWS4-HMAC-SHA256
        20261128T000000Z
        X-Amz-Credential=AKIAEXAMPLE/20261128/eu-west-2/s3/aws4_request
        X-Amz-Security-Token=SECRETTOKENSECRETTOKEN</StringToSign></Error>
        """
        let s = summary(xml)
        #expect(s.count <= 201)
        #expect(s.hasSuffix("…"))
        #expect(!s.contains("X-Amz-Credential"))
        #expect(!s.contains("SECRETTOKEN"))
        #expect(s.contains("SignatureDoesNotMatch"))
    }

    @Test func jsonMessageIsAlsoCapped() {
        let long = String(repeating: "m", count: 300)
        #expect(summary(#"{"message": "\#(long)"}"#).count == 201)
    }

    @Test func jsonWithoutKnownKeysFallsBackToText() {
        #expect(summary(#"{"detail": "x"}"#) == #"{"detail": "x"}"#)
    }
}
