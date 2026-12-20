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

    private static func newestFirst(_ first: HostDataGroup, _ second: HostDataGroup) -> Bool {
        if first.date == second.date {
            return first.objectID.uriRepresentation().absoluteString
                < second.objectID.uriRepresentation().absoluteString
        }
        return first.date > second.date
    }
}
