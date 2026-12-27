import CoreData
import Foundation

struct PersistenceController {
    static let shared = PersistenceController()

    static var preview: PersistenceController = {
        let result = PersistenceController(inMemory: true)
        let viewContext = result.container.viewContext
        do {
            try viewContext.save()
        } catch {
            // Replace this implementation with code to handle the error appropriately.
            // fatalError() causes the application to generate a crash log and terminate. You should not use this function in a shipping application, although it may be useful during development.
            let nsError = error as NSError
            fatalError("Unresolved error \(nsError), \(nsError.userInfo)")
        }
        return result
    }()

    let container: NSPersistentCloudKitContainer

    init(inMemory: Bool = false) {
        container = NSPersistentCloudKitContainer(name: "DataModel")
        if inMemory {
            container.persistentStoreDescriptions.first!.url = URL(fileURLWithPath: "/dev/null")
        } else {
            container.configureUITestStorageIfRequested()
        }
        container.loadPersistentStores(completionHandler: { _, error in
            if let error = error as NSError? {
                // Replace this implementation with code to handle the error appropriately.
                // fatalError() causes the application to generate a crash log and terminate. You should not use this function in a shipping application, although it may be useful during development.

                /*
                 Typical reasons for an error here include:
                 * The parent directory does not exist, cannot be created, or disallows writing.
                 * The persistent store is not accessible, due to permissions or data protection when the device is locked.
                 * The device is out of space.
                 * The store could not be migrated to the current model version.
                 Check the error message to determine what the actual problem was.
                 */
                fatalError("Unresolved error \(error), \(error.userInfo)")
            }
        })
    }
}

extension NSPersistentCloudKitContainer {
    /// A test keeps its own on-disk history across app relaunches without sharing
    /// saved lookups, usage records or CloudKit changes with other tests.
    func configureUITestStorageIfRequested() {
        #if DEBUG
            guard let value = ProcessInfo.processInfo.environment["NETUTILS_UI_TEST_STORE_ID"],
                  let identifier = UUID(uuidString: value) else { return }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("NetUtilsUITests", isDirectory: true)
                .appendingPathComponent(identifier.uuidString, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                fatalError("Could not create UI test storage: \(error)")
            }
            for description in persistentStoreDescriptions {
                description.url = directory.appendingPathComponent("\(name).sqlite")
                description.cloudKitContainerOptions = nil
            }
        #endif
    }
}
