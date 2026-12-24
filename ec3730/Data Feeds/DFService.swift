//
//  DFService.swift
//  ec3730
//
//  Created by Zachary Gorak on 10/16/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import CoreData
import Foundation

protocol Service: AnyObject {
    var name: String { get }
    var description: String { get }
    func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint?

    var usage: Int { get set }

    func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T
}

extension Service {
    var usage: Int {
        get {
            let search = NSPredicate(format: "serviceName like %@", argumentArray: [name])
            var result: [ServiceUsage]?
            if let context = AppDelegate.persistantStore?.viewContext {
                context.performAndWait {
                    let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
                    request.predicate = search
                    result = try? context.fetch(request)
                }
                return result?.count ?? 0
            }
            return 0
        }

        set { recordUsage() }
    }

    func clearUsage(completion block: (() -> Void)? = nil) {
        let search = NSPredicate(format: "serviceName like %@", argumentArray: [name])
        if let context = AppDelegate.persistantStore?.newBackgroundContext() {
            let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
            request.predicate = search
            // this is async block
            context.perform {
                let results = try? context.fetch(request)
                guard let objects = results else {
                    block?()
                    return
                }

                for object in objects {
                    context.delete(object)
                }
                if (try? context.save()) != nil {
                    NotificationCenter.default.post(name: ToolUsageStore.didChange, object: nil)
                }

                block?()
            }
        }
    }

    var usageToday: Int {
        let calendar = NSCalendar.current
        let endDate = NSDate()
        let startDate = calendar.date(byAdding: .day, value: -1, to: endDate as Date)! as NSDate
        let search = NSPredicate(format: "(date >= %@) AND serviceName like %@", argumentArray: [startDate, name])
        if let context = AppDelegate.persistantStore?.viewContext {
            var result: [ServiceUsage]?
            context.performAndWait {
                let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
                request.predicate = search
                result = try? context.fetch(request)
            }
            return result?.count ?? 0
        }
        return 0
    }

    var usageMonth: Int {
        let calendar = NSCalendar.current
        let endDate = NSDate()
        let startDate = calendar.date(byAdding: .month, value: -1, to: endDate as Date)! as NSDate
        let search = NSPredicate(format: "date >= %@ AND serviceName like %@", argumentArray: [startDate, name])
        if let context = AppDelegate.persistantStore?.viewContext {
            var result: [ServiceUsage]?
            context.performAndWait {
                let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
                request.predicate = search
                result = try? context.fetch(request)
            }
            return result?.count ?? 0
        }
        return 0
    }

    var usageYear: Int {
        let calendar = NSCalendar.current
        let endDate = NSDate()
        let startDate = calendar.date(byAdding: .year, value: -1, to: endDate as Date)! as NSDate
        let search = NSPredicate(format: "date >= %@ AND serviceName like %@", argumentArray: [startDate, name])
        if let context = AppDelegate.persistantStore?.viewContext {
            var result: [ServiceUsage]?
            context.performAndWait {
                let request = NSFetchRequest<ServiceUsage>(entityName: "ServiceUsage")
                request.predicate = search
                result = try? context.fetch(request)
            }
            return result?.count ?? 0
        }
        return 0
    }
}
