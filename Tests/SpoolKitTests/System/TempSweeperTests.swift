import Testing
import Foundation
@testable import SpoolKit

@Suite struct TempSweeperTests {
    let fm = FileManager.default

    private func makeDir() throws -> URL {
        let dir = fm.temporaryDirectory.appendingPathComponent("spool-sweep-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func removesOnlyStaleSubdirectories() throws {
        let root = try makeDir()
        defer { try? fm.removeItem(at: root) }
        let now = Date()
        let stale = root.appendingPathComponent("stale", isDirectory: true)
        let fresh = root.appendingPathComponent("fresh", isDirectory: true)
        let file = root.appendingPathComponent("old-file.txt")
        try fm.createDirectory(at: stale, withIntermediateDirectories: true)
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: stale.appendingPathComponent("audio.m4a"))
        try Data("x".utf8).write(to: file)
        let old = now.addingTimeInterval(-25 * 3600)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: stale.path)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: fresh.path)

        TempSweeper.sweep(root, olderThan: 24 * 3600, now: now)

        #expect(!fm.fileExists(atPath: stale.path))
        #expect(fm.fileExists(atPath: fresh.path))
        #expect(fm.fileExists(atPath: file.path))
    }

    @Test func missingDirectoryIsIgnored() {
        let missing = fm.temporaryDirectory.appendingPathComponent("spool-missing-\(UUID().uuidString)")
        TempSweeper.sweep(missing, olderThan: 60, now: Date())
        #expect(!fm.fileExists(atPath: missing.path))
    }
}
