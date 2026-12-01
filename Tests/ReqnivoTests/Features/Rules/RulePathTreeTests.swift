import XCTest
@testable import Reqnivo

final class RulePathTreeTests: XCTestCase {
    func testGroupsHostsAndCompactsCommonPaths() throws {
        let rules = [
            rule("second.test", "/api/v1/items"),
            rule("api.test", "/api/v1/orders/list"),
            rule("api.test", "/api/v1/orders/create"),
            rule("api.test", "/api/v1/users/me")
        ]
        let tree = RulePathTree.nodes(for: rules)
        XCTAssertEqual(tree.map(\.title), ["api.test", "second.test"])
        let api = try XCTUnwrap(tree.first)
        XCTAssertEqual(api.ruleCount, 3)
        XCTAssertEqual(api.children.map(\.title), ["/api/v1"])
        let routes = try XCTUnwrap(api.children.first)
        XCTAssertEqual(routes.children.map(\.title), ["/orders", "users/me"])
        XCTAssertEqual(routes.children.first?.children.map(\.title), ["create", "list"])
        XCTAssertEqual(api.ancestors(of: rules[1].id)?.count, 3)
        XCTAssertEqual(tree.last?.children.first?.title, "api/v1/items")
    }

    func testVariantsQueriesWildcardsAndEncodedSlashesAreNotLostOrSplitAsFolders() throws {
        var first = rule("api.test", "/items?next=/a/b")
        first.status = 500
        var second = first
        second.id = UUID().uuidString
        second.method = "POST"
        let encoded = rule("api.test", "/files/a%2Fb")
        let wildcard = rule("*.test", "/v?/items/*")
        let tree = RulePathTree.nodes(for: [first, second, encoded, wildcard])
        let api = try XCTUnwrap(tree.first { $0.title == "api.test" })
        let items = try XCTUnwrap(api.children.first { $0.title == "/items" })
        XCTAssertEqual(items.children.map(\.ruleID), [first.id, second.id])
        XCTAssertEqual(items.children.map(\.title), ["(this path)?next=/a/b", "(this path)?next=/a/b"])
        XCTAssertEqual(api.children.first { $0.ruleID == encoded.id }?.title, "files/a%2Fb")
        XCTAssertEqual(tree.first { $0.title == "*.test" }?.children.first?.title, "v?/items/*")
        XCTAssertEqual(tree.reduce(0) { $0 + $1.ruleCount }, 4)
    }

    func testImportedURLPatternsKeepPortsProtocolsAndUnsupportedPatternsVisible() throws {
        var imported = rule("*", "/*")
        imported.urlPattern = "*://[::1]:9443/api/v1/items?page=*"
        var unscoped = rule("*", "/*")
        unscoped.urlPattern = "*example.test*/items/*"
        let tree = RulePathTree.nodes(for: [imported, unscoped])
        XCTAssertEqual(tree.first { $0.title == "[::1]:9443" }?.children.first?.title, "api/v1/items?page=*")
        XCTAssertEqual(tree.first { $0.title == "Other URL patterns" }?.children.first?.title, unscoped.urlPattern)
        XCTAssertEqual(tree.reduce(0) { $0 + $1.ruleCount }, 2)
    }

    func testRulesForTheFolderPathAreDistinctFromTrailingSlashesAndTheHostRoot() throws {
        let root = rule("api.test", "/")
        let plain = rule("api.test", "/items")
        let trailing = rule("api.test", "/items/")
        let query = rule("api.test", "/items?next=/a/b")
        let host = try XCTUnwrap(RulePathTree.nodes(for: [root, plain, trailing, query]).first)
        let items = try XCTUnwrap(host.children.first { $0.title == "/items" })
        XCTAssertEqual(items.children.map(\.title), ["(this path)", "(this path)?next=/a/b", "/"])
        XCTAssertEqual(items.children.map(\.ruleID), [plain.id, query.id, trailing.id])
        XCTAssertEqual(host.children.first { $0.ruleID == root.id }?.title, "/")
    }

    func testGroupIDsStayStableWhenFilteringAndSamePathKeepsAllTwoHundredVariants() throws {
        let rules = (0..<200).map { _ in rule("api.test", "/api/v1/items") }
        let full = try XCTUnwrap(RulePathTree.nodes(for: rules).first)
        let filtered = try XCTUnwrap(RulePathTree.nodes(for: Array(rules.prefix(100))).first)
        XCTAssertEqual(full.id, filtered.id)
        XCTAssertEqual(full.children.first?.id, filtered.children.first?.id)
        XCTAssertEqual(full.children.first?.children.map(\.ruleID), rules.map(\.id))
        XCTAssertEqual(full.ruleCount, 200)
        XCTAssertTrue(RulePathTree.nodes(for: []).isEmpty)
    }

    private func rule(_ host: String, _ path: String) -> DebugRule {
        var rule = DebugRule()
        rule.host = host
        rule.path = path
        return rule
    }
}
