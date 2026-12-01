import Foundation

/// Backoff schedule for polling transcode status.
public struct PollSchedule: Sendable, Equatable {
    public var delays: [Duration]

    public init(delays: [Duration]) {
        self.delays = delays
    }

    /// Total of all delays, in milliseconds.
    public var totalMilliseconds: Int {
        delays.reduce(0) { $0 + Self.milliseconds($1) }
    }

    /// Delays start at 500 ms, grow 1.5x each, are capped at 5 s, and sum to
    /// `min(max(60, 2 * durationSeconds), 1800)` seconds (last delay trimmed).
    public static func forDuration(seconds: Int) -> PollSchedule {
        let ceiling = min(max(60, 2 * max(0, seconds)), 1800) * 1000
        var delays: [Duration] = []
        var elapsed = 0
        var next = 500.0
        while elapsed < ceiling {
            let step = min(Int(next.rounded()), 5000, ceiling - elapsed)
            delays.append(.milliseconds(step))
            elapsed += step
            next = min(next * 1.5, 5000)
        }
        return PollSchedule(delays: delays)
    }

    static func milliseconds(_ d: Duration) -> Int {
        let c = d.components
        return Int(c.seconds) * 1000 + Int(c.attoseconds / 1_000_000_000_000_000)
    }
}
