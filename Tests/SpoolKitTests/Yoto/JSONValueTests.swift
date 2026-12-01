import Foundation
import Testing
@testable import SpoolKit

private func fixtureData(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite struct JSONValueTests {
    @Test func roundTripsFixture() throws {
        let first = try JSONDecoder().decode(JSONValue.self, from: fixtureData("content_existing"))
        let encoded = try JSONEncoder().encode(first)
        let second = try JSONDecoder().decode(JSONValue.self, from: encoded)
        #expect(first == second)
        #expect(first["card"]?["content"]?["playbackType"]?.stringValue == "linear")
    }

    @Test func keepsNullsAndIntegers() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"a":null,"b":60,"c":1.5,"d":true}"#.utf8))
        #expect(value["a"] == .null)
        #expect(value["b"] == .int(60))
        #expect(value["c"] == .double(1.5))
        #expect(value["d"] == .bool(true))
        let text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        #expect(text.contains(#""b":60"#))
        #expect(!text.contains("60.0"))
        #expect(text.contains(#""a":null"#))
    }

    @Test func subscriptSetsOnObjectsOnly() {
        var obj = JSONValue.object([:])
        obj["x"] = .int(1)
        #expect(obj["x"]?.intValue == 1)
        var str = JSONValue.string("s")
        str["x"] = .int(1)
        #expect(str == .string("s"))
        #expect(JSONValue.double(2.6).intValue == 3)
        #expect(JSONValue.array([.null]).arrayValue == [.null])
    }
}
