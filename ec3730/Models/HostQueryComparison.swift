import Foundation

/// Compares saved payloads without querying services or depending on their current response models.
struct HostQueryComparison {
    struct FieldChange: Identifiable, Equatable {
        let path: [String]
        let earlier: String?
        let later: String?

        /// JSON Pointer escaping keeps keys containing slashes or tildes distinct.
        var id: String {
            path.map { $0.replacingOccurrences(of: "~", with: "~0")
                .replacingOccurrences(of: "/", with: "~1")
            }.joined(separator: "/")
        }

        var field: String {
            path.isEmpty ? "$" : path.map { "[\(String(reflecting: $0))]" }.joined()
        }
    }

    enum Availability: Equatable {
        case both, earlierOnly, laterOnly
    }

    struct ServiceChange: Identifiable {
        let service: String
        let availability: Availability
        let fields: [FieldChange]

        var id: String { service }
        var hasChanges: Bool { !fields.isEmpty }
    }

    let services: [ServiceChange]

    var changedServiceCount: Int { services.filter(\.hasChanges).count }

    init(earlier: [String: Data], later: [String: Data]) {
        services = Set(earlier.keys).union(later.keys).sorted().map { service in
            let before = earlier[service]
            let after = later[service]
            let availability: Availability = before == nil ? .laterOnly
                : after == nil ? .earlierOnly : .both
            let fields: [FieldChange]
            if before == after {
                fields = []
            } else if let before, let after,
                      let beforeJSON = try? JSONSerialization.jsonObject(
                          with: before, options: .fragmentsAllowed
                      ),
                      let afterJSON = try? JSONSerialization.jsonObject(
                          with: after, options: .fragmentsAllowed
                      ) {
                fields = Self.compare(beforeJSON, afterJSON, path: [])
            } else {
                fields = [FieldChange(path: [], earlier: before.map(Self.displayPayload),
                                      later: after.map(Self.displayPayload))]
            }
            return ServiceChange(service: service, availability: availability, fields: fields)
        }
    }

    private static func compare(_ earlier: Any?, _ later: Any?, path: [String]) -> [FieldChange] {
        if let before = earlier as? [String: Any], let after = later as? [String: Any] {
            return Set(before.keys).union(after.keys).sorted().flatMap { field in
                compare(before[field], after[field], path: path + [field])
            }
        }

        // Arrays are shown as a whole so inserted elements do not produce misleading index-by-index changes.
        let before = earlier.map(displayJSON)
        let after = later.map(displayJSON)
        return before == after ? [] : [FieldChange(path: path, earlier: before, later: after)]
    }

    private static func displayPayload(_ data: Data) -> String {
        if let value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) {
            return displayJSON(value)
        }
        return String(data: data, encoding: .utf8) ?? "Base64: \(data.base64EncodedString())"
    }

    private static func displayJSON(_ value: Any) -> String {
        // Sorted keys make formatting and object-key order irrelevant, including inside arrays.
        guard let data = try? JSONSerialization.data(
            withJSONObject: value,
            options: [.fragmentsAllowed, .sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        ), let text = String(data: data, encoding: .utf8) else {
            return String(describing: value)
        }
        return text
    }
}
