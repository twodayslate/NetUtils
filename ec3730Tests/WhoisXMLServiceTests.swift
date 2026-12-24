import XCTest
@testable import ec3730

final class WhoisXMLServiceTests: XCTestCase {
    /// Fields from the response that left the placeholder lookup's WHOIS card blank.
    private let googleComResponse = Data("""
        {
          "WhoisRecord": {
            "domainName": "google.com",
            "createdDate": "1997-09-15T04:00:00Z",
            "updatedDate": "2024-08-02T02:17:33.000+00:00",
            "expiresDate": "2028-09-14T07:00:00.000+00:00",
            "createdDateNormalized": "1997-09-15 04:00:00 UTC",
            "updatedDateNormalized": "2024-08-02 02:17:33 UTC",
            "expiresDateNormalized": "2028-09-14 07:00:00 UTC",
            "registrarName": "Markmonitor Inc.",
            "registrant": {
              "name": "REDACTED REGISTRANT",
              "organization": "REDACTED FOR PRIVACY"
            },
            "nameServers": { "hostNames": ["ns1.google.com", "ns2.google.com"] },
            "audit": {
              "createdDate": "2026-12-24 12:00:05 UTC",
              "updatedDate": "2026-12-24 12:00:05 UTC"
            },
            "registryData": {
              "domainName": "google.com",
              "parseCode": 127,
              "rawText": "Domain Name: GOOGLE.COM",
              "whoisServer": "https://rdap.verisign.com/com/v1",
              "nameServers": { "hostNames": ["ns1.google.com", "ns2.google.com"] },
              "createdDate": "1997-09-15T04:00:00Z",
              "updatedDate": "2019-09-09T15:39:04Z",
              "expiresDate": "2028-09-14T04:00:00Z",
              "audit": {
                "createdDate": "2026-12-24 12:00:05 UTC",
                "updatedDate": "2026-12-24 12:00:05 UTC"
              }
            }
          }
        }
    """.utf8)

    @MainActor
    func testGoogleComResponsePopulatesWHOISAndRestoresHistory() throws {
        let response = try WhoisXMLService.decoder().decode(Coordinate.self, from: googleComResponse)
        let record = response.whoisRecord
        XCTAssertEqual(record.domainName, "google.com")
        XCTAssertEqual(record.createdDate, record.createdDateNormalized)
        XCTAssertEqual(record.updatedDate, try utcDate("2024-08-02T02:17:33Z"))
        XCTAssertEqual(record.updatedDate, record.updatedDateNormalized)
        XCTAssertEqual(record.expiresDate, try utcDate("2028-09-14T07:00:00Z"))
        XCTAssertEqual(record.expiresDate, record.expiresDateNormalized)
        XCTAssertEqual(record.registryData.expiresDate, try utcDate("2028-09-14T04:00:00Z"))
        XCTAssertEqual(record.nameServers?.hostNames, ["ns1.google.com", "ns2.google.com"])
        XCTAssertNil(record.nameServers?.rawText)
        XCTAssertNil(record.registryData.nameServers?.rawText)
        XCTAssertEqual(record.registrant?.organization, "REDACTED FOR PRIVACY")
        XCTAssertNil(record.registrant?.rawText)

        let model = WhoisXmlWhoisSectionModel()
        let savedData = try model.configure(with: record)
        XCTAssertFalse(model.content.isEmpty)
        XCTAssertNotNil(model.dataToCopy)
        XCTAssertTrue(model.content.contains { $0.json["Registrar"] as? String == "Markmonitor Inc." })

        let restored = WhoisXmlWhoisSectionModel()
        _ = try restored.configure(with: savedData)
        XCTAssertEqual(restored.content.count, model.content.count)
        let savedRecord = try JSONDecoder().decode(WhoisRecord.self, from: savedData)
        XCTAssertEqual(savedRecord.expiresDate, record.expiresDate)
        XCTAssertEqual(savedRecord.updatedDate, record.updatedDate)
    }

    func testISOAndLegacyDateFormatsRemainSupported() throws {
        let expected = try utcDate("2024-08-02T02:17:33Z")
        for value in [
            "2024-08-02T02:17:33.000+00:00",
            "2024-08-02T02:17:33.000Z",
            "2024-08-02T02:17:33Z",
            "2024-08-02 02:17:33 UTC",
            "2024-08-02 02:17:33.000 +0000",
            "2024-08-02T07:47:33.000+05:30",
            "2024-08-01T19:17:33.000-07:00",
        ] {
            XCTAssertEqual(try decodeDate(value), expected, value)
        }
        let fractional = try decodeDate("2024-08-02T02:17:33.123456+00:00")
        XCTAssertEqual(fractional.timeIntervalSince(expected), 0.123456, accuracy: 0.001)
    }

    func testDatesWithoutTimezoneUseUTC() throws {
        let originalTimezone = NSTimeZone.default
        NSTimeZone.default = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 60 * 60))
        defer { NSTimeZone.default = originalTimezone }

        XCTAssertEqual(try decodeDate("2024-08-02 02:17:33"), try utcDate("2024-08-02T02:17:33Z"))
        XCTAssertEqual(try decodeDate("2024-08-02"), try utcDate("2024-08-02T00:00:00Z"))
    }

    func testRawTextCanBeMissingNullOrPresent() throws {
        let cases: [(String, String?)] = [
            ("", nil),
            (#", "rawText": null"#, nil),
            (#", "rawText": "Original WHOIS text""#, "Original WHOIS text"),
        ]
        for (field, expected) in cases {
            let nameserverData = Data(#"{"hostNames": ["ns1.google.com"]\#(field)}"#.utf8)
            let nameservers = try WhoisXMLService.decoder().decode(
                WhoisRecordNameServers.self, from: nameserverData
            )
            let registry = try WhoisXMLService.decoder().decode(
                RegistryDataNameServers.self, from: nameserverData
            )
            XCTAssertEqual(nameservers.hostNames, ["ns1.google.com"])
            XCTAssertEqual(nameservers.rawText, expected)
            XCTAssertNil(nameservers.with(rawText: .some(nil)).rawText)
            XCTAssertEqual(registry.rawText, expected)

            let registrantData = Data(#"{"organization": "Example"\#(field)}"#.utf8)
            let registrant = try WhoisXMLService.decoder().decode(Registrant.self, from: registrantData)
            XCTAssertEqual(registrant.organization, "Example")
            XCTAssertEqual(registrant.rawText, expected)
            XCTAssertNil(registrant.with(rawText: .some(nil)).rawText)
        }
    }

    func testInvalidDatesStillReportTheFailingField() {
        XCTAssertThrowsError(try decodeDate("not a date")) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected a date decoding failure, received \(error)")
            }
            XCTAssertEqual(context.codingPath.map(\.stringValue), ["date"])
        }
    }

    private func decodeDate(_ value: String) throws -> Date {
        struct Response: Decodable { let date: Date }
        let data = try JSONEncoder().encode(["date": value])
        return try WhoisXMLService.decoder().decode(Response.self, from: data).date
    }

    private func utcDate(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }
}
