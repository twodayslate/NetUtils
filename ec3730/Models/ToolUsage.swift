import CoreData
import Foundation

/// One completed tool invocation, including cached results and personal API keys.
/// The existing event store contains dates and service names only.
struct ToolUsageEvent: Identifiable, Equatable {
    let id: String
    let toolID: String
    let date: Date
}

enum UsageMetric: String, CaseIterable, Identifiable {
    case uses, credits
    var id: Self {
        self
    }

    var title: LocalizedStringResource {
        self == .uses ? "Tool Uses" : "Credits"
    }

    var unit: LocalizedStringResource {
        self == .uses ? "uses" : "credits"
    }

    func value(_ tool: CreditToolUsage) -> Int {
        self == .uses ? tool.uses : tool.credits
    }

    func value(_ bucket: CreditUsageBucket) -> Int {
        self == .uses ? bucket.uses : bucket.credits
    }
}

extension Service {
    var usageServiceID: String {
        if let id = creditServiceID { return id }
        if self is FreeWhois.LookupService { return "directWhois" }
        if self is LocalDns.IPLookupService { return "localDNS" }
        if self is URLParsedFeed.URLLookupService { return "urlParse" }
        if self is CloudflareFamilyDNS.LookupService { return "familyDNS" }
        return "service:" + name
    }

    /// Append directly, without fetching the previous total first.
    func recordUsage() {
        ToolUsageStore.record(name: name)
    }
}

enum ToolUsageStore {
    static let didChange = Notification.Name("NetUtilsToolUsageDidChange")

    /// Exact legacy service names retain attribution without changing the store schema.
    private static let serviceIDsByName: [String: String] = {
        let services = WhoisXml.current.services + GoogleWebRisk.current.services + Treg.current.services
            + LocalDns.current.services + URLParsedFeed.current.services + CloudflareFamilyDNS.current.services + FreeWhois.current.services
        return Dictionary(services.map { ($0.name, $0.usageServiceID) }, uniquingKeysWith: { first, _ in first })
    }()

    static func toolID(for name: String) -> String {
        serviceIDsByName[name] ?? "service:" + name
    }

    static func record(name: String, date: Date = .now, context: NSManagedObjectContext? = AppDelegate.persistantStore?.viewContext) {
        guard let context else { return }
        context.performAndWait {
            let event = ServiceUsage(context: context)
            event.serviceName = name
            event.date = date
            do {
                try context.save()
                NotificationCenter.default.post(name: didChange, object: nil)
            } catch {
                // A statistics failure must not turn a completed lookup into a failed charge.
                context.delete(event)
                NSLog("Unable to save tool usage: %@", error.localizedDescription)
            }
        }
    }

    @MainActor
    static func history(context: NSManagedObjectContext? = nil) async throws -> [ToolUsageEvent] {
        guard let context = context ?? AppDelegate.persistantStore?.newBackgroundContext() else { throw CocoaError(.persistentStoreOperation) }
        return try await context.perform {
            let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
            request.fetchBatchSize = 500
            return try context.fetch(request).compactMap { row in
                guard let date = row.date, let name = row.serviceName else { return nil }
                return ToolUsageEvent(id: row.objectID.uriRepresentation().absoluteString,
                                      toolID: toolID(for: name), date: date)
            }
        }
    }

    @MainActor
    static func clear(toolID: String? = nil, context: NSManagedObjectContext? = nil) async throws {
        guard let context = context ?? AppDelegate.persistantStore?.newBackgroundContext() else { throw CocoaError(.persistentStoreOperation) }
        try await context.perform {
            let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
            for row in try context.fetch(request) {
                if toolID == nil || row.serviceName.map({ Self.toolID(for: $0) }) == toolID { context.delete(row) }
            }
            try context.save()
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }
}
