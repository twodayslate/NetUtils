import CoreData

public class HostDataGroup: NSManagedObject, Identifiable {
    @NSManaged public var date: Date
    @NSManaged public var url: URL
    /// would be great if this was an ordered set but obj-c and nsmanaged doesn't like that
    @NSManaged public var results: Set<HostData>

    convenience init(context: NSManagedObjectContext, url: URL, data: Set<HostData> = Set<HostData>()) {
        guard let entity = NSEntityDescription.entity(forEntityName: "HostDataGroup", in: context) else {
            fatalError("No entity named HostDataGroup")
        }
        self.init(entity: entity, insertInto: context)

        results = data
        self.url = url
        date = Date()
    }
}

extension HostDataGroup {
    /// Only earlier snapshots of the exact URL are valid baselines.
    static func earlierQueriesRequest(for group: HostDataGroup) -> NSFetchRequest<HostDataGroup> {
        let request = NSFetchRequest<HostDataGroup>(entityName: "HostDataGroup")
        request.predicate = NSPredicate(
            format: "url == %@ AND date < %@", group.url as NSURL, group.date as NSDate
        )
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchBatchSize = 25
        return request
    }

    var savedQueryResults: [String: Data] {
        // Keep the latest result if an imported snapshot contains a service more than once.
        let ordered = results.sorted {
            if $0.date == $1.date {
                let firstID = $0.objectID.uriRepresentation().absoluteString
                let secondID = $1.objectID.uriRepresentation().absoluteString
                return firstID < secondID
            }
            return $0.date < $1.date
        }
        return ordered.reduce(into: [:]) { $0[$1.service] = $1.data }
    }

    /// ❇️ The @FetchRequest property wrapper in the ContentView will call this function
    static func fetchAllRequest(limit: Int? = nil) -> NSFetchRequest<HostDataGroup> {
        let request: NSFetchRequest<HostDataGroup> = HostDataGroup.fetchRequest() as! NSFetchRequest<HostDataGroup>
        if let limit {
            request.fetchLimit = limit
        }
        // ❇️ The @FetchRequest property wrapper in the ContentView requires a sort descriptor
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

        return request
    }
}
