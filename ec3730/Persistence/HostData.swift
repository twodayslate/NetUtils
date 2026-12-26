import CoreData

/// Only save a reason code. Provider error text can contain request details.
enum HostLookupFailure: String, LocalizedError, CaseIterable {
    case timeout, offline, invalidURL, hostNotFound, connection, decoding, insufficientCredits, other

    init(_ error: Error) {
        switch error {
        case let saved as Self: self = saved
        case DNSResolverError.timeout: self = .timeout
        case let network as URLError: self = Self(networkCode: network.code)
        case is DecodingError: self = .decoding
        case CreditError.insufficientBalance: self = .insufficientCredits
        default: self = .other
        }
    }

    private init(networkCode: URLError.Code) {
        switch networkCode {
        case .timedOut: self = .timeout
        case .notConnectedToInternet, .networkConnectionLost: self = .offline
        case .badURL, .unsupportedURL: self = .invalidURL
        case .cannotFindHost, .dnsLookupFailed: self = .hostNotFound
        case .cannotConnectToHost: self = .connection
        default: self = .other
        }
    }

    var errorDescription: String? {
        switch self {
        case .timeout: String(localized: "The request timed out. Try again.")
        case .offline: String(localized: "Check your internet connection and try again.")
        case .invalidURL: String(localized: "Enter a valid domain or URL and try again.")
        case .hostNotFound: String(localized: "The host couldn’t be found.")
        case .connection: String(localized: "The server couldn’t be reached.")
        case .decoding: String(localized: "The response couldn’t be read.")
        case .insufficientCredits: String(localized: "There weren’t enough credits for this tool.")
        case .other: String(localized: "Try the lookup again later.")
        }
    }
}

public class HostData: NSManagedObject {
    @NSManaged public var service: String
    @NSManaged public var data: Data
    @NSManaged public var date: Date

    /// Successful payloads are UTF-8. A non-UTF-8 tag keeps failures distinct from
    /// provider data without changing the existing CloudKit record type.
    private static let failureTag = Data([0xFF]) + Data("HostFailure/1/".utf8)

    static func failurePayload(_ failure: HostLookupFailure) -> Data {
        failureTag + Data(failure.rawValue.utf8)
    }

    var failure: HostLookupFailure? {
        guard data.starts(with: Self.failureTag) else { return nil }
        let code = String(decoding: data.dropFirst(Self.failureTag.count), as: UTF8.self)
        return HostLookupFailure(rawValue: code) ?? .other
    }

    @MainActor
    convenience init?(context: NSManagedObjectContext, section: HostSectionModel) {
        let payload: Data
        if let error = section.lookupFailure {
            payload = Self.failurePayload(HostLookupFailure(error))
        } else if let text = section.dataToCopy {
            payload = Data(text.utf8)
        } else {
            return nil
        }
        self.init(context: context, service: section.service, data: payload)
    }

    convenience init(context: NSManagedObjectContext, service: Service, data: Data) {
        guard let entity = NSEntityDescription.entity(forEntityName: "HostDataEntity", in: context) else {
            fatalError("No entity named HostData")
        }
        self.init(entity: entity, insertInto: context)

        self.service = service.name
        self.data = data
        date = Date()
    }
}
