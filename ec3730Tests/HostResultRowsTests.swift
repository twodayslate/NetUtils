import XCTest
@testable import ec3730

final class HostResultRowsTests: XCTestCase {
    func testDuplicateRecordsKeepDistinctIdentitiesAcrossContentUpdates() {
        let records = Array(repeating: CopyCellType.row(title: "Record", content: "example.com"), count: 500)
        let original = HostResultRow.flattened([.multiple(title: "Domains", contents: records)], section: "discovery", collapsed: [])
        XCTAssertEqual(original.count, 501)
        XCTAssertEqual(Set(original.map(\.id)).count, 501)

        var changed = records
        changed[250] = .row(title: "Record", content: "updated.example.com")
        let updated = HostResultRow.flattened([.multiple(title: "Domains", contents: changed)], section: "discovery", collapsed: [])
        XCTAssertEqual(original.map(\.id), updated.map(\.id), "Updating a value must reconfigure its cell without replacing its identity")
        let anotherCard = HostResultRow.flattened([.multiple(title: "Domains", contents: records)], section: "reverse-whois", collapsed: [])
        XCTAssertTrue(Set(original.map(\.id)).isDisjoint(with: anotherCard.map(\.id)))
    }

    func testCollapsingParentPreservesNestedExpansionAndSiblingIdentities() {
        let contents: [CopyCellType] = [
            .multiple(title: "Outer", contents: [
                .row(title: "First", content: "a"),
                .multiple(title: "Inner", contents: [.row(title: "Nested", content: "b")]),
            ]),
            .row(title: "Sibling", content: "c"),
        ]
        let outer = HostResultRowID(section: "card", path: [0])
        let inner = HostResultRowID(section: "card", path: [0, 1])
        let expanded = HostResultRow.flattened(contents, section: "card", collapsed: [])
        XCTAssertEqual(expanded.map(\.depth), [0, 1, 1, 2, 0])
        let nestedCollapsed = HostResultRow.flattened(contents, section: "card", collapsed: [inner])
        XCTAssertEqual(nestedCollapsed.map(\.id.path), [[0], [0, 0], [0, 1], [1]])
        let parentCollapsed = HostResultRow.flattened(contents, section: "card", collapsed: [outer, inner])
        XCTAssertEqual(parentCollapsed.map(\.id.path), [[0], [1]])
        XCTAssertEqual(parentCollapsed.last?.id, expanded.last?.id)
        let reopened = HostResultRow.flattened(contents, section: "card", collapsed: [inner])
        XCTAssertEqual(reopened.map(\.id), nestedCollapsed.map(\.id))
    }
}
