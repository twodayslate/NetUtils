import Combine
import CoreData

public class HostDataGroup: NSManagedObject, Identifiable {
    @NSManaged public var date: Date
    @NSManaged public var url: URL
    /// would be great if this was an ordered set but obj-c and nsmanaged doesn't like that
    @NSManaged public var results: Set<HostData>
    @NSManaged private var storedResultCount: NSNumber?
    @NSManaged private var storedFailureCount: NSNumber?

    convenience init(context: NSManagedObjectContext, url: URL, data: Set<HostData> = Set<HostData>()) {
        guard let entity = NSEntityDescription.entity(forEntityName: "HostDataGroup", in: context) else {
            fatalError("No entity named HostDataGroup")
        }
        self.init(entity: entity, insertInto: context)

        results = data
        storedResultCount = NSNumber(value: data.count)
        storedFailureCount = NSNumber(value: data.count { $0.failure != nil })
        self.url = url
        date = Date()
    }
}

extension HostDataGroup {
    var isAvailable: Bool { !isDeleted && managedObjectContext != nil }

    typealias ResultCounts = (successes: Int, failed: Int)

    /// New snapshots can render without fetching the results relationship.
    var resultCounts: ResultCounts? {
        guard let total = storedResultCount?.intValue,
              let failed = storedFailureCount?.intValue else { return nil }
        return (total - failed, failed)
    }

    /// Synced results can arrive after their group. Observe committed changes because the
    /// background count can't see pending edits. Child-only saves may omit the parent ID.
    @MainActor
    func observeLegacyResultCounts(_ update: (ResultCounts) -> Void) async {
        guard let context = managedObjectContext, let coordinator = context.persistentStoreCoordinator else {
            return
        }
        let identifier = objectID
        let center = NotificationCenter.default
        let saves = center.publisher(for: NSManagedObjectContext.didSaveObjectIDsNotification,
                                     object: coordinator)
        let merges = center.publisher(for: NSManagedObjectContext.didMergeChangesObjectIDsNotification,
                                      object: context)
        let remote = center.publisher(for: .NSPersistentStoreRemoteChange, object: coordinator)
        let keys = [NSInsertedObjectIDsKey, NSUpdatedObjectIDsKey, NSDeletedObjectIDsKey,
                    NSRefreshedObjectIDsKey, NSInvalidatedObjectIDsKey]

        // Subscribe before counting and keep one pending refresh if a save races the fetch.
        let (changes, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let observer = saves.merge(with: merges)
            .filter { @Sendable notification in
                keys.contains { changeKey in
                    let changed = notification.userInfo?[changeKey] as? Set<NSManagedObjectID>
                    return changed?.contains {
                        $0 == identifier || $0.entity.name == "HostDataEntity"
                    } == true
                }
            }
            .merge(with: remote)
            .sink { @Sendable _ in signal.yield(()) }
        defer { observer.cancel() }

        var previous: ResultCounts?
        signal.yield(())
        for await _ in changes {
            guard !Task.isCancelled, isAvailable, resultCounts == nil else { break }
            guard let counts = try? await legacyResultCounts(), !Task.isCancelled else { continue }
            if let previous, previous == counts { continue }
            previous = counts
            update(counts)
        }
    }

    /// Older snapshots can include tagged failures. Count in the store off the main queue
    /// without loading payloads into memory or rewriting the user's synced history.
    @MainActor
    func legacyResultCounts() async throws -> ResultCounts {
        guard isAvailable, let coordinator = managedObjectContext?.persistentStoreCoordinator else {
            throw CancellationError()
        }
        let identifier = objectID
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return try await context.perform {
            let request = NSFetchRequest<HostData>(entityName: "HostDataEntity")
            request.predicate = NSPredicate(format: "relationship == %@", identifier)
            let total = try context.count(for: request)
            let failures = HostLookupFailure.allCases.map(HostData.failurePayload)
            request.predicate = NSPredicate(format: "relationship == %@ AND data IN %@", identifier, failures)
            let failed = try context.count(for: request)
            return (total - failed, failed)
        }
    }

    @MainActor
    convenience init?(context: NSManagedObjectContext, url: URL, sections: [HostSectionModel]) {
        let results = Set(sections.compactMap { HostData(context: context, section: $0) })
        guard !results.isEmpty else { return nil }
        self.init(context: context, url: url, data: results)
    }

    static func queriesRequest(for address: URL) -> NSFetchRequest<HostDataGroup> {
        let request = fetchAllRequest()
        request.predicate = NSPredicate(format: "url == %@", address as NSURL)
        request.fetchBatchSize = 25
        return request
    }

    static func queriesRequest(for group: HostDataGroup) -> NSFetchRequest<HostDataGroup> {
        guard group.isAvailable else {
            let request = fetchAllRequest()
            request.predicate = NSPredicate(value: false)
            return request
        }
        return queriesRequest(for: group.url)
    }

    /// Remove the owned payloads too: the legacy relationship uses a nullify deletion rule.
    static func deleteSavedLookups(_ groups: [HostDataGroup], in context: NSManagedObjectContext) throws {
        do {
            for group in groups where group.isAvailable {
                group.results.forEach(context.delete)
                context.delete(group)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Only earlier snapshots of the exact URL are valid baselines.
    static func earlierQueriesRequest(for group: HostDataGroup) -> NSFetchRequest<HostDataGroup> {
        let request = NSFetchRequest<HostDataGroup>(entityName: "HostDataGroup")
        if group.isAvailable {
            request.predicate = NSPredicate(
                format: "url == %@ AND date < %@", group.url as NSURL, group.date as NSDate
            )
        } else {
            request.predicate = NSPredicate(value: false)
        }
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchBatchSize = 25
        return request
    }

    var savedQueryResults: [String: Data] {
        guard isAvailable else { return [:] }
        // Keep the latest result if an imported snapshot contains a service more than once.
        let ordered = results.sorted {
            if $0.date == $1.date {
                let firstID = $0.objectID.uriRepresentation().absoluteString
                let secondID = $1.objectID.uriRepresentation().absoluteString
                return firstID < secondID
            }
            return $0.date < $1.date
        }
        return ordered.reduce(into: [:]) { values, result in
            if let failure = result.failure {
                values[result.service] = Data(String(localized: "Lookup failed — \(failure.localizedDescription)").utf8)
            } else {
                values[result.service] = result.data
            }
        }
    }

    /// ❇️ The @FetchRequest property wrapper in the ContentView will call this function
    static func fetchAllRequest(limit: Int? = nil) -> NSFetchRequest<HostDataGroup> {
        let request = NSFetchRequest<HostDataGroup>(entityName: "HostDataGroup")
        if let limit {
            request.fetchLimit = limit
        }
        // ❇️ The @FetchRequest property wrapper in the ContentView requires a sort descriptor
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

        return request
    }
}
