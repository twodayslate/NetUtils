import SwiftUI

#if DEBUG
    final class HostDemoFixtureDiscovery: WhoisXMLLookupSectionModel {
        required init() { super.init(api: .discovery) }

        override func query(url address: URL? = nil) async throws -> Data {
            latestQueriedUrl = address
            latestQueryDate = .now
            let data = Data(#"{"domainsCount":0,"domainsList":[]}"#.utf8)
            return try configure(with: data) ?? data
        }
    }

    /// Local-only second section for the guide's rerun UI test.
    final class HostDemoFixtureDNS: LocalDnsModel {
        override func query(url: URL? = nil) async throws -> Data {
            latestQueriedUrl = url
            latestQueryDate = .now
            if ProcessInfo.processInfo.arguments.contains("Host-Demo-Offline") {
                throw URLError(.notConnectedToInternet)
            }
            if ProcessInfo.processInfo.arguments.contains("Host-Demo-Empty-DNS") {
                return try configure(addresses: [])
            }
            if ProcessInfo.processInfo.arguments.contains("Host-Demo-Fail-After-Hide") {
                // Keep the rerun in flight until the UI test changes the filter.
                let parser = HostTool.urlParse.serviceName
                for await hidden in HostViewModel.shared.$hiddenReplayTools.values
                    where hidden.contains(parser) {
                    throw DNSResolverError.timeout
                }
                throw CancellationError()
            }
            if ProcessInfo.processInfo.arguments.contains("Host-Demo-DNS-Failure") {
                throw DNSResolverError.timeout
            }
            return try configure(addresses: ["192.0.2.1"])
        }
    }
#endif

/// Opt-in diagnostics using the real discovery parser and host card hierarchy.
/// Launch a Debug build with UI-Testing Host-Scroll-Repro. No lookup is submitted.
enum HostScrollReproduction {
    #if DEBUG
        static var isEnabled: Bool {
            let arguments = ProcessInfo.processInfo.arguments
            return arguments.contains("UI-Testing") && arguments.contains("Host-Scroll-Repro")
        }

        static var includesAllCards: Bool {
            isEnabled && ProcessInfo.processInfo.arguments.contains("Host-Scroll-All-Cards")
        }

        @MainActor
        static func configureIfRequested() {
            guard isEnabled else { return }
            let host = HostViewModel.shared
            let parsed = UrlParsedModel()
            let url = URL(string: includesAllCards ? "https://example.com/" : "https://google.com/")!
            _ = try? parsed.configure(url: url)
            parsed.latestQueriedUrl = url
            let discovery = WhoisXMLLookupSectionModel(api: .discovery)
            let domains = (1 ... 500).map { index in
                let labels = index.isMultiple(of: 5)
                    ? "a-long-subdomain-label.with-several-levels.of-discovered-hostnames."
                    : ""
                return "host-\(index).\(labels)example.com"
            }
            if let data = try? JSONSerialization.data(withJSONObject: ["domainsCount": domains.count, "domainsList": domains]) {
                _ = try? discovery.configure(with: data)
            }
            let models: [HostSectionModel]
            if includesAllCards {
                models = HostSectionModel.availableModels().map { model in
                    if let lookup = model as? WhoisXMLLookupSectionModel, lookup.api == .discovery { return discovery }
                    if model is UrlParsedModel { return parsed }
                    if let dns = model as? LocalDnsModel {
                        _ = try? dns.configure(addresses: ["192.0.2.1", "2001:db8::1"])
                    } else {
                        _ = try? model.initDemoData()
                    }
                    return model
                }
            } else {
                let domainInfo = WhoisXMLLookupSectionModel(api: .domainInfo)
                _ = try? domainInfo.initDemoData()
                models = [parsed, discovery, domainInfo]
            }
            host.hiddenTools = []
            for model in models {
                UserDefaults.standard.set(true, forKey: "HostViewSection.isExpanded." + model.service.name)
            }
            host.sections = models.map {
                HostViewSection(model: host, sectionModel: $0)
            }
        }
    #endif
}

struct HostScrollDiagnostics: ViewModifier {
    static func recordRefresh(rows: Int, reconfigured: Int, applied: Bool) {
        #if DEBUG
            guard HostScrollReproduction.isEnabled else { return }
            Trace.shared.refreshes += 1
            Trace.shared.reconfiguredRows += reconfigured
            Trace.shared.snapshotApplications += applied ? 1 : 0
            Trace.shared.resultRows = rows
        #endif
    }

    static func recordCellConfiguration() {
        #if DEBUG
            guard HostScrollReproduction.isEnabled else { return }
            Trace.shared.cellConfigurations += 1
        #endif
    }

    static func record(_ scroll: UIScrollView, save: Bool = false) {
        #if DEBUG
            guard HostScrollReproduction.isEnabled else { return }
            let phase = scroll.isDecelerating ? "decelerating" : scroll.isDragging ? "interacting" : "idle"
            Trace.shared.phase = phase
            Trace.shared.append(Sample(offset: scroll.contentOffset.y, height: scroll.contentSize.height,
                                       viewport: scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom))
            if save {
                Trace.shared.save()
                let layout = ["frameTop": scroll.convert(scroll.bounds, to: nil).minY,
                              "frameBottom": scroll.convert(scroll.bounds, to: nil).maxY,
                              "insetTop": scroll.adjustedContentInset.top,
                              "insetBottom": scroll.adjustedContentInset.bottom]
                if let data = try? JSONSerialization.data(withJSONObject: layout, options: [.sortedKeys]) {
                    try? data.write(to: URL.documentsDirectory.appending(path: "host-scroll-layout.json"), options: .atomic)
                }
            }
        #endif
    }

    func body(content: Content) -> some View {
        #if DEBUG
            if HostScrollReproduction.isEnabled {
                content
                    .onScrollGeometryChange(for: Sample.self) { geometry in
                        Sample(offset: geometry.contentOffset.y, height: geometry.contentSize.height,
                               viewport: geometry.containerSize.height)
                    } action: { _, sample in
                        Trace.shared.append(sample)
                    }
                    .onScrollPhaseChange { _, phase in
                        Trace.shared.phase = String(describing: phase)
                        if phase == .idle { Trace.shared.save() }
                    }
            } else {
                content
            }
        #else
            content
        #endif
    }

    #if DEBUG
        private struct Sample: Equatable, Codable {
            var offset: CGFloat
            var height: CGFloat
            var viewport: CGFloat
        }

        @MainActor
        private final class Trace {
            static let shared = Trace()
            struct Frame: Codable {
                var time: TimeInterval
                var phase: String
                var geometry: Sample
            }

            var phase = "idle"
            private var frames: [Frame] = []
            var refreshes = 0
            var reconfiguredRows = 0
            var snapshotApplications = 0
            var resultRows = 0
            var cellConfigurations = 0

            func append(_ sample: Sample) {
                frames.append(Frame(time: ProcessInfo.processInfo.systemUptime, phase: phase, geometry: sample))
            }

            func save() {
                let url = URL.documentsDirectory.appending(path: "host-scroll-trace.json")
                guard let data = try? JSONEncoder().encode(frames) else { return }
                try? data.write(to: url, options: .atomic)
                let metrics = ["refreshes": refreshes, "reconfiguredRows": reconfiguredRows,
                               "snapshotApplications": snapshotApplications, "resultRows": resultRows,
                               "cellConfigurations": cellConfigurations]
                if let data = try? JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys]) {
                    try? data.write(to: URL.documentsDirectory.appending(path: "host-results-metrics.json"), options: .atomic)
                }
            }
        }
    #endif
}
