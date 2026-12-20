import Combine
import Foundation
import SwiftUI

@MainActor
class HostViewModel: ObservableObject {
    @Published var sections: [HostViewSection] {
        didSet {
            order = sections.map(\.sectionModel.service.name)
        }
    }

    static var hiddenKey = "hostviewmodel.hidden"
    /** The key used to determine the section order */
    static var orderKey = "hostviewmodel.order"

    @Published var order: [String] {
        didSet {
            UserDefaults.standard.set(order, forKey: Self.orderKey)
        }
    }

    @Published var hidden: [String] {
        didSet {
            print("did set \(hidden.count) v \(sections.count)")
            UserDefaults.standard.set(hidden, forKey: Self.hiddenKey)
            objectWillChange.send()
            generateVisibleSections()
        }
    }

    init() {
        order = UserDefaults.standard.object(forKey: HostViewModel.orderKey) as? [String] ?? []
        hidden = UserDefaults.standard.object(forKey: HostViewModel.hiddenKey) as? [String] ?? []
        sections = []
        generateVisibleSections()
    }

    static var shared: HostViewModel = .init()

    private func generateVisibleSections() {
        var all_sections = [
            LocalDnsModel(),
            WhoisXmlWhoisSectionModel(),
            WhoisXmlDnsSectionModel(),
            WhoisXmlReputationSectionModel(),
            WhoIsXmlContactsSectionModel(),
            WhoIsXmlGeoLocationSectionModel(),
            WhoIsXmlCategorizationSectionModel(),
            GoogleWebRiskSectionModel(),
            CloudflareFamilyDNSSectionModel(),
            UrlParsedModel(),
        ]
        all_sections.removeAll(where: { self.hidden.contains($0.service.name) })

        var ordered_sections = [HostSectionModel]()

        for sectionName in order {
            if let section = all_sections.first(where: { $0.service.name == sectionName }) {
                ordered_sections.append(section)
                all_sections.removeAll(where: { $0 == section })
            }
        }
        ordered_sections.append(contentsOf: all_sections)

        sections = ordered_sections.map {
            HostViewSection(model: self, sectionModel: $0)
        }
    }

    @Published var isQuerying: Bool = false

    private var latestRequestID: UUID?
    private var queryTasks = [Task<Error?, Never>]()

    func query(url: URL? = nil, completion block: (([Error]) -> Void)? = nil) async {
        cancel()
        let requestID = UUID()
        latestRequestID = requestID
        isQuerying = true
        await StoreKitModel.shared.refreshEntitlements()
        guard latestRequestID == requestID else { return }

        let tasks: [Task<Error?, Never>] = sections.map { section in
            Task {
                guard !Task.isCancelled, self.latestRequestID == requestID else { return nil }
                do {
                    _ = try await section.sectionModel.query(url: url)
                    return nil
                } catch {
                    return error
                }
            }
        }
        queryTasks = tasks

        var errors = [Error]()
        for task in tasks {
            if let error = await task.value {
                errors.append(error)
            }
        }
        // Only the current lookup may finish the UI state or save its results to history.
        guard latestRequestID == requestID else { return }
        latestRequestID = nil
        queryTasks.removeAll()
        isQuerying = false
        block?(errors)
    }

    func cancel() {
        latestRequestID = nil
        for task in queryTasks {
            task.cancel()
        }
        queryTasks.removeAll()
        isQuerying = false
    }
}
