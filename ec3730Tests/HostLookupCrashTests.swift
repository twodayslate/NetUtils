import SwiftUI
import XCTest
@testable import ec3730

@MainActor
final class HostLookupCrashTests: XCTestCase {
    func testDNSTimeoutResumesCheckedContinuationOnce() async {
        do {
            let _: [String] = try await withCheckedThrowingContinuation { continuation in
                DNSResolver.resolve(host: "\(UUID().uuidString).invalid", timeout: 0.000001) { error, addresses in
                    if let error { continuation.resume(throwing: error) } else {
                        continuation.resume(returning: addresses ?? [])
                    }
                }
            }
            XCTFail("Expected the DNS deadline to expire")
        } catch {
            XCTAssertTrue(error is DNSResolverError)
        }
        // A late CFHost callback must not resume the completed continuation.
        try? await Task.sleep(for: .milliseconds(100))
    }

    func testDNSDeadlineAlsoRunsForWorkerThreadCallers() async {
        let completed = expectation(description: "Worker lookup timed out once")
        completed.assertForOverFulfill = true
        DispatchQueue.global().async {
            DNSResolver.resolve(host: "\(UUID().uuidString).invalid", timeout: 0.000001) { error, addresses in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(error is DNSResolverError)
                XCTAssertNil(addresses)
                completed.fulfill()
            }
        }
        await fulfillment(of: [completed], timeout: 2)
        try? await Task.sleep(for: .milliseconds(100))
    }

    func testSuccessfulDNSLookupCancelsItsTimeout() async {
        let completed = expectation(description: "Loopback resolved once")
        completed.assertForOverFulfill = true
        DNSResolver.resolve(host: "127.0.0.1", timeout: 0.2) { error, addresses in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(error)
            XCTAssertTrue(addresses?.contains("127.0.0.1") == true)
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 2)
        try? await Task.sleep(for: .milliseconds(300))
    }

    func testLocalToolResultsRestoreFromPlaceholderHistory() throws {
        let context = PersistenceController(inMemory: true).container.viewContext
        let url = try XCTUnwrap(CachedLookupPolicy.inputURL(""))
        let samples: [(HostSectionModel, Data)] = try [
            (LocalDnsModel(), JSONEncoder().encode(["127.0.0.1"])),
            (UrlParsedModel(), JSONEncoder().encode(url)),
        ]
        for (model, payload) in samples {
            _ = try model.configure(with: payload)
            let saved = HostData(context: context, service: model.service, data: payload)
            let group = HostDataGroup(context: context, url: url, data: [saved])
            let restored = try XCTUnwrap(HostSectionModel.configure(with: saved, group: group))
            XCTAssertEqual(restored.content, model.content)
            XCTAssertEqual(restored.latestQueriedUrl, url)
            XCTAssertEqual(restored.latestData, payload)
        }
    }

    func testSuccessfulLargeHostResultsRemainResponsive() async throws {
        let suite = "HostRendering-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let records = (0 ..< 1000).map { index in
            ["domain": "host\(index).google.com", "firstSeen": "2026-01-01", "lastVisit": "2026-12-24"]
        }
        let large = try JSONSerialization.data(withJSONObject: ["result": records, "size": records.count])
        for section in model.sections {
            let item = section.sectionModel
            if let lookup = item as? WhoisXMLLookupSectionModel,
               [.reverseNS, .reverseMX, .subdomains].contains(lookup.api) {
                _ = try item.configure(with: large)
            } else {
                _ = try? item.initDemoData()
            }
        }
        let context = PersistenceController(inMemory: true).container.viewContext
        let controller = UIHostingController(rootView: NavigationStack {
            HostView().environmentObject(model).environment(\.managedObjectContext, context)
        })
        try await assertResponsiveDisplay(controller)
    }

    func testLargeExpandedHostResultRemainsResponsive() async throws {
        let model = WhoisXMLLookupSectionModel(api: .reverseNS)
        let records = (0 ..< 3000).map { index in
            ["domain": "host\(index).google.com", "firstSeen": "2026-01-01", "lastVisit": "2026-12-24"]
        }
        let payload = try JSONSerialization.data(withJSONObject: ["result": records])
        _ = try model.configure(with: payload)
        let controller = try UIHostingController(rootView: HostViewSectionFocusView(
            model: model, url: XCTUnwrap(URL(string: "https://google.com")), date: .now
        ))
        try await assertResponsiveDisplay(controller)
        let saved = try XCTUnwrap(model.latestData)
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual((restored["result"] as? [[String: String]])?.count, records.count)
    }

    func testLargeDiscoveryCardRemainsResponsive() async throws {
        let suite = "DiscoveryRendering-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // This card must remain responsive even when it is the only enabled tool.
        defaults.set(HostSectionModel.availableModels().map(\.service.name).filter {
            $0 != WhoisXMLHostAPI.discovery.name
        }, forKey: HostViewModel.disabledToolsKey)
        let model = HostViewModel(defaults: defaults)
        XCTAssertEqual(model.sections.count, 1)
        let discovery = try XCTUnwrap(model.sections.first?.sectionModel as? WhoisXMLLookupSectionModel)
        XCTAssertEqual(discovery.api, .discovery)
        let domains = (0 ..< 10000).map { "host\($0).google.com" }
        let payload = try JSONSerialization.data(withJSONObject: ["domainsList": domains, "domainsCount": domains.count])
        _ = try discovery.configure(with: payload)
        let context = PersistenceController(inMemory: true).container.viewContext
        let controller = UIHostingController(rootView: NavigationStack {
            HostView().environmentObject(model).environment(\.managedObjectContext, context)
        }.defaultAppStorage(defaults))
        try await assertResponsiveDisplay(controller)
        // Rendering only visible rows must not truncate copy, share, or history.
        let saved = try XCTUnwrap(discovery.latestData)
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual(restored["domainsList"] as? [String], domains)
    }

    private func assertResponsiveDisplay<Content: View>(_ controller: UIHostingController<Content>,
                                                        file: StaticString = #filePath, line: UInt = #line) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousKey = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        defer {
            window.isHidden = true
            previousKey?.makeKey()
        }
        let started = Date()
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        // Yield to the run loop: eager offscreen layout used to block this for
        // more than six seconds and allocate over a gigabyte of view graphs.
        try await Task.sleep(for: .seconds(1))
        let elapsed = Date().timeIntervalSince(started)
        print("Host result display responsiveness: \(elapsed) seconds")
        XCTAssertLessThan(elapsed, 3, "Large results must leave the main run loop responsive", file: file, line: line)
        XCTAssertNotNil(controller.view.window, file: file, line: line)
    }
}
