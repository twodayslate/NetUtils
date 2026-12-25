import CoreData

/// A thread is derived from saved snapshots; its identity survives a newer lookup or deletion.
struct HostQueryThread: Identifiable {
    let id: String
    let address: URL
    let lookups: [HostDataGroup]

    var latest: HostDataGroup { lookups[0] }

    static func grouped(_ entries: [HostDataGroup]) -> [HostQueryThread] {
        let available = entries.filter(\.isAvailable)
        return Dictionary(grouping: available, by: { $0.url.absoluteString }).values.map { entries in
            HostQueryThread(lookups: ordered(entries))
        }.sorted {
            if $0.latest.date == $1.latest.date { return $0.id < $1.id }
            return $0.latest.date > $1.latest.date
        }
    }

    private init(lookups: [HostDataGroup]) {
        address = lookups[0].url
        id = address.absoluteString
        self.lookups = lookups
    }

    static func ordered(_ entries: [HostDataGroup]) -> [HostDataGroup] {
        entries.filter(\.isAvailable).sorted(by: newestFirst)
    }

    /// Keep a selected historical lookup as the later result. For the oldest lookup,
    /// use its next newer neighbor so it can still be compared without jumping to today.
    static func comparisonPair(
        in entries: [HostDataGroup], laterID: NSManagedObjectID?, earlierID: NSManagedObjectID?
    ) -> (earlier: HostDataGroup, later: HostDataGroup)? {
        let snapshots = ordered(entries)
        guard snapshots.count > 1 else { return nil }
        let requestedIndex = snapshots.firstIndex { $0.objectID == laterID } ?? 0
        let laterIndex = min(requestedIndex, snapshots.count - 2)
        let earlierOptions = snapshots.dropFirst(laterIndex + 1)
        let earlier = earlierOptions.first { $0.objectID == earlierID } ?? snapshots[laterIndex + 1]
        return (earlier, snapshots[laterIndex])
    }

    private static func newestFirst(_ first: HostDataGroup, _ second: HostDataGroup) -> Bool {
        if first.date == second.date {
            return first.objectID.uriRepresentation().absoluteString
                < second.objectID.uriRepresentation().absoluteString
        }
        return first.date > second.date
    }
}
