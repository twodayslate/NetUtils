struct PingStatistics {
    private(set) var transmitted = 0
    private(set) var received = 0
    private(set) var minimumLatencyMilliseconds: Double?
    private(set) var maximumLatencyMilliseconds: Double?
    private var latencySumMilliseconds = 0.0

    var packetLossPercentage: Double {
        guard transmitted > 0 else { return 0 }
        return Double(transmitted - received) / Double(transmitted) * 100
    }

    var averageLatencyMilliseconds: Double? {
        guard received > 0 else { return nil }
        return latencySumMilliseconds / Double(received)
    }

    /// A missing latency records a failed attempt rather than a successful reply.
    mutating func record(latencyMilliseconds: Double?) {
        transmitted += 1
        guard let latencyMilliseconds else { return }

        received += 1
        latencySumMilliseconds += latencyMilliseconds
        let previousMinimum = minimumLatencyMilliseconds ?? latencyMilliseconds
        let previousMaximum = maximumLatencyMilliseconds ?? latencyMilliseconds
        minimumLatencyMilliseconds = min(previousMinimum, latencyMilliseconds)
        maximumLatencyMilliseconds = max(previousMaximum, latencyMilliseconds)
    }
}
