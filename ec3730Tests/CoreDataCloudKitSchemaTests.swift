import CoreData
import XCTest
@testable import ec3730

final class CoreDataCloudKitSchemaTests: XCTestCase {
    func testGeneratedContractCoversEveryCompiledCoreDataModel() throws {
        struct Contract: Decodable {
            let models: [String: [String]]
            let recordTypes: [String: [String: String]]
        }
        let contractURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "CloudKitCoreData", withExtension: "json"))
        let contract = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: contractURL))
        let urls = try XCTUnwrap(Bundle(for: AppDelegate.self).urls(forResourcesWithExtension: "momd", subdirectory: nil))
        var models = [String: [String]]()
        var records = [String: [String: String]]()
        for url in urls {
            let model = try XCTUnwrap(NSManagedObjectModel(contentsOf: url))
            models[url.deletingPathExtension().lastPathComponent] = try model.entities.map { try XCTUnwrap($0.name) }.sorted()
            for entity in model.entities {
                let recordName = try "CD_" + XCTUnwrap(entity.name)
                XCTAssertNil(records[recordName], "Models must not share record types")
                XCTAssertNil(entity.superentity, "Add generator support before using inheritance")
                var fields = ["CD_entityName": "STRING"]
                for attribute in entity.attributesByName.values where !attribute.isTransient {
                    let key = "CD_" + attribute.name
                    XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil)
                    switch attribute.attributeType {
                    case .integer16AttributeType, .integer32AttributeType, .integer64AttributeType, .booleanAttributeType:
                        fields[key] = "INT64"
                    case .floatAttributeType, .doubleAttributeType:
                        fields[key] = "DOUBLE"
                    case .stringAttributeType, .UUIDAttributeType, .URIAttributeType:
                        fields[key] = "STRING"
                    case .dateAttributeType:
                        fields[key] = "TIMESTAMP"
                    case .binaryDataAttributeType:
                        fields[key] = "BYTES"
                    default:
                        XCTFail("Unsupported attribute: \(recordName).\(key)")
                    }
                    if attribute.attributeType == .stringAttributeType || attribute.attributeType == .binaryDataAttributeType {
                        fields[key + "_ckAsset"] = "ASSET"
                    }
                }
                for relationship in entity.relationshipsByName.values where !relationship.isTransient {
                    let inverse = try XCTUnwrap(relationship.inverseRelationship)
                    XCTAssertTrue(relationship.isOptional)
                    XCTAssertFalse(relationship.isOrdered)
                    XCTAssertFalse(relationship.isToMany && inverse.isToMany, "Add CDMR support before using many-to-many relationships")
                    if !relationship.isToMany {
                        fields["CD_" + relationship.name] = "STRING"
                    }
                }
                records[recordName] = fields
            }
        }
        XCTAssertEqual(models, contract.models, "The schema generator must discover every model built into the app")
        XCTAssertEqual(records, contract.recordTypes, "Regenerate the CloudKit contract after changing a model")
    }
}
