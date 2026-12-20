import XCTest
@testable import ec3730

final class PingStatisticsTests: XCTestCase {
    func testPartialPacketLossAveragesOnlySuccessfulReplies() throws {
        var statistics = PingStatistics()
        for latency: Double? in [10, 20, nil, 30, 40] {
            statistics.record(latencyMilliseconds: latency)
        }

        XCTAssertEqual(statistics.transmitted, 5)
        XCTAssertEqual(statistics.received, 4)
        XCTAssertEqual(statistics.packetLossPercentage, 20, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(statistics.averageLatencyMilliseconds), 25, accuracy: 0.0001)
        XCTAssertEqual(statistics.minimumLatencyMilliseconds, 10)
        XCTAssertEqual(statistics.maximumLatencyMilliseconds, 40)
    }

    func testSuccessfulRepliesIncludeZeroLatency() throws {
        var statistics = PingStatistics()
        for latency in [0.0, 10, 20] {
            statistics.record(latencyMilliseconds: latency)
        }

        XCTAssertEqual(statistics.transmitted, 3)
        XCTAssertEqual(statistics.received, 3)
        XCTAssertEqual(statistics.packetLossPercentage, 0)
        XCTAssertEqual(try XCTUnwrap(statistics.averageLatencyMilliseconds), 10, accuracy: 0.0001)
        XCTAssertEqual(statistics.minimumLatencyMilliseconds, 0)
        XCTAssertEqual(statistics.maximumLatencyMilliseconds, 20)
    }

    func testCompletePacketLossHasNoLatency() {
        var statistics = PingStatistics()
        for _ in 0 ..< 5 {
            statistics.record(latencyMilliseconds: nil)
        }

        XCTAssertEqual(statistics.transmitted, 5)
        XCTAssertEqual(statistics.received, 0)
        XCTAssertEqual(statistics.packetLossPercentage, 100)
        XCTAssertNil(statistics.averageLatencyMilliseconds)
        XCTAssertNil(statistics.minimumLatencyMilliseconds)
        XCTAssertNil(statistics.maximumLatencyMilliseconds)
    }

    func testNoAttemptsHaveNoLatencyOrPacketLoss() {
        let statistics = PingStatistics()

        XCTAssertEqual(statistics.transmitted, 0)
        XCTAssertEqual(statistics.received, 0)
        XCTAssertEqual(statistics.packetLossPercentage, 0)
        XCTAssertNil(statistics.averageLatencyMilliseconds)
    }
}
