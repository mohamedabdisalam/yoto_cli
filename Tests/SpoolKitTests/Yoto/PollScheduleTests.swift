import Testing
@testable import SpoolKit

@Suite struct PollScheduleTests {
    @Test func firstDelayIs500ms() {
        #expect(PollSchedule.forDuration(seconds: 10).delays.first == .milliseconds(500))
    }

    @Test func noDelayExceeds5s() {
        for d in [10, 600, 1200, 7200] {
            #expect(PollSchedule.forDuration(seconds: d).delays.allSatisfy { $0 <= .seconds(5) })
        }
    }

    @Test func delaysGrowByOnePointFive() {
        let d = PollSchedule.forDuration(seconds: 10).delays
        #expect(d[1] == .milliseconds(750))
        #expect(d[2] == .milliseconds(1125))
    }

    @Test(arguments: [(10, 60), (600, 1200), (1200, 1800), (7200, 1800)])
    func totalMatchesCeiling(clip: Int, expected: Int) {
        #expect(PollSchedule.forDuration(seconds: clip).totalMilliseconds == expected * 1000)
    }
}
