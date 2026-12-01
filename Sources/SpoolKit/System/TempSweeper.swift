import Foundation

/// Removes run directories left behind by a killed `spool add`.
public enum TempSweeper {
    /// Best effort: deletes subdirectories of `dir` last modified more than `age` before `now`.
    /// Plain files and unreadable entries are left alone; errors are ignored.
    public static func sweep(_ dir: URL, olderThan age: TimeInterval, now: Date) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        let cutoff = now.addingTimeInterval(-age)
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff
            else { continue }
            try? fm.removeItem(at: entry)
        }
    }
}
