import Foundation
import SwiftWhois

/// A saved, copyable representation of every field returned by SwiftWhois.
struct FreeWhoisRecord: Codable, Equatable, Sendable {
    var domainName: String?
    var registrar: String?
    var registrarWhoisServer: String?
    var registrantContactEmail: String?
    var registrant: String?
    var creationDate: String?
    var expirationDate: String?
    var updateDate: String?
    var nameServers: [String]?
    var domainStatus: [String]?
    var rawData: String?
}

extension FreeWhoisRecord {
    init(_ result: WhoisData) {
        domainName = result.domainName
        registrar = result.registrar
        registrarWhoisServer = result.registrarWhoisServer
        registrantContactEmail = result.registrantContactEmail
        registrant = result.registrant
        creationDate = result.creationDate
        expirationDate = result.expirationDate
        updateDate = result.updateDate
        nameServers = result.nameServers
        domainStatus = result.domainStatus
        rawData = result.rawData
    }
}
