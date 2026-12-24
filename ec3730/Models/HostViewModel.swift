import Combine
import Foundation
import SwiftUI

@MainActor
class HostViewModel: ObservableObject {
    enum QueryOutcome {
        case blocked(Error)
        case completed([Error])

        var errors: [Error] {
            switch self {
            case let .blocked(error): return [error]
            case let .completed(errors): return errors
            }
        }
    }

    @Published var sections: [HostViewSection] {
        didSet {
            order = sections.map(\.sectionModel.service.name)
        }
    }

    // Preserve the existing preference key: hiding previously disabled a tool.
    static var disabledToolsKey = "hostviewmodel.hidden"
    static let knownWhoisServicesKey = "hostviewmodel.knownWhoisServices"
    static var hiddenToolsKey = "hostviewmodel.hiddenTools"
    /** The key used to determine the section order */
    static var orderKey = "hostviewmodel.order"

    @Published var order: [String] {
        didSet {
            defaults.set(order, forKey: Self.orderKey)
        }
    }

    @Published var disabledTools: [String] {
        didSet {
            defaults.set(disabledTools, forKey: Self.disabledToolsKey)
            generateEnabledSections()
        }
    }

    /// Presentation only; hidden tools remain enabled for lookups and history.
    @Published var hiddenTools: [String] {
        didSet {
            defaults.set(hiddenTools, forKey: Self.hiddenToolsKey)
        }
    }

    var visibleSections: [HostViewSection] {
        sections.filter { !hiddenTools.contains($0.sectionModel.service.name) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let availableNames = Set(HostSectionModel.availableModels().map(\.service.name))
        order = (defaults.stringArray(forKey: Self.orderKey) ?? []).filter { availableNames.contains($0) }
        var disabled = (defaults.stringArray(forKey: Self.disabledToolsKey) ?? []).filter { availableNames.contains($0) }
        let hidden = (defaults.stringArray(forKey: Self.hiddenToolsKey) ?? []).filter { availableNames.contains($0) }
        hiddenTools = hidden
        defaults.set(hidden, forKey: Self.hiddenToolsKey)
        // Migrate the old opt-in default once. A partially enabled catalog is a customized selection.
        let previouslyOptIn = Set(defaults.stringArray(forKey: Self.knownWhoisServicesKey) ?? [])
            .intersection(WhoisXMLHostAPI.allCases.map(\.name))
        if !previouslyOptIn.isEmpty, previouslyOptIn.isSubset(of: Set(disabled)) {
            disabled.removeAll { previouslyOptIn.contains($0) }
        }
        disabledTools = disabled
        defaults.set(disabled, forKey: Self.disabledToolsKey)
        defaults.removeObject(forKey: Self.knownWhoisServicesKey)
        sections = []
        generateEnabledSections()
    }

    static var shared: HostViewModel = .init()

    func setToolVisibility(_ name: String, isVisible: Bool) {
        if isVisible {
            hiddenTools.removeAll { $0 == name }
        } else if !hiddenTools.contains(name) {
            hiddenTools.append(name)
        }
    }

    func setToolEnabled(_ name: String, isEnabled: Bool) {
        if isEnabled {
            disabledTools.removeAll { $0 == name }
        } else if !disabledTools.contains(name) {
            disabledTools.append(name)
        }
    }

    func moveVisibleTool(_ name: String, by offset: Int) {
        let visible = visibleSections
        guard let index = visible.firstIndex(where: { $0.sectionModel.service.name == name }),
              visible.indices.contains(index + offset),
              let source = sections.firstIndex(of: visible[index]),
              let destination = sections.firstIndex(of: visible[index + offset]) else { return }

        // Swap visible neighbors while keeping hidden tools in their existing slots.
        sections.swapAt(source, destination)
    }

    private func generateEnabledSections() {
        var all_sections = HostSectionModel.availableModels()
        all_sections.removeAll(where: { self.disabledTools.contains($0.service.name) })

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

    var estimatedCreditCost: Int { sections.reduce(0) { $0 + $1.sectionModel.creditCost } }

    func estimatedCreditCost(for url: URL?) -> Int {
        sections.reduce(0) { $0 + $1.sectionModel.creditCost(for: url) }
    }

    func query(url: URL? = nil, completion block: ((QueryOutcome) -> Void)? = nil) async {
        cancel()
        let requestID = UUID()
        latestRequestID = requestID
        isQuerying = true
        let store = StoreKitModel.shared
        if estimatedCreditCost(for: url) > 0 {
            if !store.hasCheckedEntitlements { await store.refreshEntitlements() }
            await store.wallet.refresh()
        }
        guard latestRequestID == requestID else { return }

        let cost = estimatedCreditCost(for: url)
        if cost > 0, (store.creditBalance ?? 0) < cost {
            isQuerying = false
            latestRequestID = nil
            let error: Error = store.creditBalance == nil ? CreditError.unavailable
                : CreditError.insufficientBalance(required: cost, available: store.creditBalance ?? 0)
            block?(.blocked(error))
            return
        }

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
        block?(.completed(errors))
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
