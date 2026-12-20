import Foundation

struct ScanReport: Codable, Sendable {
    let target: ScanTarget
    let started: Date
    let timing: ScanTiming
    let requestedCount: Int
    var finished: Date?
    var completed = false
    var results: [ScanPortResult] = []

    var sortedResults: [ScanPortResult] {
        results.sorted { $0.port == $1.port ? $0.transport.rawValue < $1.transport.rawValue : $0.port < $1.port }
    }

    func text() -> String {
        let heading = "NetUtils scan for \(target.hostname) (\(target.address))\n"
            + "Started: \(ISO8601DateFormatter().string(from: started))\n"
            + "\(completed ? "Completed" : "Partial scan"): \(results.count)/\(requestedCount) checks\n\n"
        let rows = sortedResults.map { result in
            var line = "\(result.port)/\(result.transport.rawValue.lowercased())\t\(result.state.title)\t\(result.serviceName)"
            line += "\t\(String(format: "%.1f", result.milliseconds)) ms\n  \(result.detail)"
            if let banner = result.banner { line += "\n  \(banner)" }
            return line
        }.joined(separator: "\n")
        return heading + rows + "\n\nService names are conventional port labels. A missing reply is inconclusive.\n"
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var report = self
        report.results = sortedResults
        return try String(decoding: encoder.encode(report), as: UTF8.self)
    }

    func csv() -> String {
        func quote(_ value: String) -> String {
            // Preserve remote banners as data when a CSV is opened in a spreadsheet.
            let safeValue = value.first.map { "=+-@\t\r\n".contains($0) } == true ? "'" + value : value
            return "\"" + safeValue.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let rows = sortedResults.map { result in
            [target.hostname, target.address, String(result.port), result.transport.rawValue,
             result.state.rawValue, result.serviceName, String(format: "%.2f", result.milliseconds),
             String(result.attempts), result.detail, result.banner ?? ""].map(quote).joined(separator: ",")
        }
        return "Host,Address,Port,Protocol,State,Conventional service,Milliseconds,Attempts,Detail,Banner\r\n"
            + rows.joined(separator: "\r\n") + "\r\n"
    }

    func xml() -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&apos;")
        }
        let ports = sortedResults.map { result in
            "  <port number=\"\(result.port)\" protocol=\"\(result.transport.rawValue.lowercased())\" state=\"\(result.state.rawValue)\" attempts=\"\(result.attempts)\">\n"
                + "    <service method=\"port-convention\">\(escape(result.serviceName))</service>\n"
                + "    <detail>\(escape(result.detail))</detail>\n"
                + "    <banner>\(escape(result.banner ?? ""))</banner>\n  </port>"
        }.joined(separator: "\n")
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            + "<netutils-scan host=\"\(escape(target.hostname))\" address=\"\(escape(target.address))\" completed=\"\(completed)\" checked=\"\(results.count)\" requested=\"\(requestedCount)\">\n"
            + ports + "\n</netutils-scan>\n"
    }
}
