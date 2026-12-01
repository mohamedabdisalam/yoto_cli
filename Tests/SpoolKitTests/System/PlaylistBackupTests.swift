import Foundation
import Testing
@testable import SpoolKit

@Suite struct PlaylistBackupTests {
    @Test func writesPrivateFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spool-backup-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("backups", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let card = JSONValue.object(["cardId": .string("card1"), "x": .null])
        let now = Date(timeIntervalSince1970: 1_764_584_430) // 2025-12-01 10:20:30 UTC
        let url = try PlaylistBackup.write(card, cardId: "card1", to: dir, now: now)
        #expect(url.lastPathComponent == "card1-20251201T102030.json")
        #expect(url.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)) == card)
    }
}
