import CoreData
import Foundation

@MainActor
enum ScheduledQueryRunner {
    static func run(_ query: ScheduledQuery,
                    loadBalance: @MainActor () async -> Int? = refreshBalance,
                    availableModels: @MainActor () -> [HostSectionModel] = HostSectionModel.availableModels,
                    saveResults: @MainActor ([HostSectionModel], URL) throws -> Void = saveHistory) async -> ScheduledQuery.RunResult {
        // Older versions could save a URL with an unsupported scheme.
        guard CachedLookupPolicy.supportedHost(for: query.url) != nil else { return .invalidURL }
        let catalog = availableModels()
        let sections = query.toolIDs().compactMap { identifier in
            catalog.first { $0.service.hostTool?.rawValue == identifier }
        }
        for section in sections {
            if let tool = section.service.hostTool { section.querySettings = query.configuration(for: tool) }
        }
        guard !sections.isEmpty, !Task.isCancelled else { return .interrupted }
        var balance: Int?
        if sections.reduce(0, { $0 + $1.creditCost(for: query.url) }) > 0 {
            balance = await loadBalance()
        }
        guard !Task.isCancelled else { return .interrupted }
        let cost = sections.reduce(0) { $0 + $1.creditCost(for: query.url) }
        if cost > 0 {
            guard let balance else { return .balanceUnavailable }
            guard balance >= cost else { return .insufficientCredits }
        }

        let errors = await withTaskGroup(of: (failed: Bool, needsCredits: Bool).self) { group in
            for section in sections {
                group.addTask { @MainActor in
                    guard !Task.isCancelled else { return (true, false) }
                    do {
                        _ = try await section.query(url: query.url)
                        return (false, false)
                    } catch {
                        guard !Task.isCancelled, !(error is CancellationError) else { return (true, false) }
                        section.recordFailure(error, for: query.url)
                        if case CreditError.insufficientBalance = error { return (true, true) }
                        return (true, false)
                    }
                }
            }
            var result = (failed: false, needsCredits: false)
            for await outcome in group {
                result.failed = result.failed || outcome.failed
                result.needsCredits = result.needsCredits || outcome.needsCredits
            }
            return result
        }
        guard !Task.isCancelled else { return .interrupted }
        do {
            try saveResults(sections, query.url)
            if errors.needsCredits { return .completedWithCreditErrors }
            return errors.failed ? .completedWithErrors : .completed
        } catch { return .failed }
    }

    private static func refreshBalance() async -> Int? {
        let store = StoreKitModel.shared
        if !store.hasCheckedEntitlements { await store.refreshEntitlements() }
        await store.wallet.refresh()
        return store.creditBalance
    }

    private static func saveHistory(_ sections: [HostSectionModel], _ url: URL) throws {
        try saveHistory(sections, url, in: PersistenceController.shared.container)
    }

    static func saveHistory(_ sections: [HostSectionModel], _ url: URL, in container: NSPersistentContainer) throws {
        // Use a separate context so a save failure cannot roll back edits in the UI.
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = container.persistentStoreCoordinator
        guard HostDataGroup(context: context, url: url, sections: sections) != nil else { return }
        let inserted = Array(context.insertedObjects)
        try context.save()
        NSManagedObjectContext.mergeChanges(fromRemoteContextSave: [NSInsertedObjectsKey: inserted.map(\.objectID)], into: [container.viewContext])
    }
}
