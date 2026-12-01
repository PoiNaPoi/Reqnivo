import AppKit
import SwiftUI
import XCTest
@testable import Reqnivo

@MainActor
final class RulesLayoutTests: XCTestCase {
    func testBreakpointPrefillIsConsumedOnceAndAutosavesWithoutChangingMapLocal() async throws {
        let model = isolatedModel()
        var map = DebugRule()
        map.bodySource = .text
        let saved = await model.saveRules([map], inlineBodies: [map.id: "{}"])
        XCTAssertTrue(saved)
        map = try XCTUnwrap(model.rules.first)
        let flow = TrafficFlow(id: "clicked", method: "PATCH", url: "https://api.test/items/7?page=2", host: "api.test",
                               status: 200, state: "complete", started: 1, duration: 0, size: 0, error: nil)
        model.openBreakpointRules(flow)
        let pendingID = try XCTUnwrap(model.pendingBreakpoint?.id)
        let pending = try XCTUnwrap(model.pendingBreakpoint)
        let group = try XCTUnwrap(RulePathTree.nodes(for: [pending]).first)
        let key = "Reqnivo.Rules.breakpoint.\(model.ruleStore.root.path).collapsed"
        UserDefaults.standard.set([group.id], forKey: key)
        XCTAssertTrue(model.showBreakpoints)
        let host = NSHostingController(rootView: RulesView(model: model, kind: .breakpoint))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        for _ in 0..<150 {
            if model.rules.contains(where: { $0.id == pendingID }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(model.pendingBreakpoint)
        let rule = try XCTUnwrap(model.rules.first { $0.id == pendingID })
        XCTAssertEqual(rule.kind, "breakpoint")
        XCTAssertEqual(rule.host, "api.test")
        XCTAssertEqual(rule.path, "/items/7?page=2")
        XCTAssertEqual(rule.method, "PATCH")
        XCTAssertTrue(rule.enabled)
        XCTAssertTrue(rule.request)
        XCTAssertFalse(rule.response)
        XCTAssertEqual(model.rules.filter { $0.kind == "mapLocal" }, [map])
        XCTAssertEqual(try model.ruleStore.load().filter { $0.id == pendingID }.count, 1)
        await layout(host)
        XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTableView }.first?.numberOfRows, 2,
                       "A new breakpoint must be revealed even if its host was previously collapsed")
        // Deliver another right-click while the window is already open.
        model.openBreakpointRules(flow)
        let nextID = try XCTUnwrap(model.pendingBreakpoint?.id)
        for _ in 0..<150 {
            if model.rules.contains(where: { $0.id == nextID }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(model.pendingBreakpoint)
        XCTAssertEqual(model.rules.filter { $0.id == pendingID }.count, 1)
        XCTAssertEqual(model.rules.filter { $0.id == nextID }.count, 1)
    }

    func testTypingInlineBodyAndSwitchingRulesKeepsTheDraft() async throws {
        let model = isolatedModel()
        model.rules = [DebugRule()]
        let pending = DebugRule()
        let group = try XCTUnwrap(RulePathTree.nodes(for: [pending]).first)
        let key = "Reqnivo.Rules.mapLocal.\(model.ruleStore.root.path).collapsed"
        UserDefaults.standard.set([group.id], forKey: key)
        let capturedBody = #"{"response":"prefilled","id":12345678901234567890}"#
        let formattedBody = try XCTUnwrap(MessagePreview.prettyJSON(capturedBody))
        model.pendingMapLocal = MapLocalPrefill(rule: pending, body: capturedBody)
        let host = NSHostingController(rootView: RulesView(model: model, kind: .mapLocal))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 1040, height: 700))
        defer { window.contentViewController = nil }
        for _ in 0..<50 {
            host.view.layoutSubtreeIfNeeded()
            if descendants(of: host.view).contains(where: { $0 is NSTextView }) { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        await layout(host)
        XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTableView }.first?.numberOfRows, 4,
                       "A captured response must be revealed even if its host was previously collapsed")
        try await browse(.priority, in: host)
        let table = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTableView }.first)
        let editor = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextView }.first)
        XCTAssertEqual(editor.string, formattedBody)
        XCTAssertNil(model.pendingMapLocal, "The pending response must be consumed only once")
        try await Task.sleep(for: .milliseconds(300))
        let valueOffset = (formattedBody as NSString).range(of: "\"prefilled\"").location
        XCTAssertEqual(editor.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: valueOffset,
                                                                effectiveRange: nil) as? NSColor, .systemGreen)
        let body = #"{"draft":"keep me"}"#
        editor.insertText(body, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await Task.sleep(for: .milliseconds(30))
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(30))
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        for _ in 0..<50 {
            host.view.layoutSubtreeIfNeeded()
            if descendants(of: host.view).compactMap({ $0 as? NSTextView }).first?.string == body { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTextView }.first?.string, body)
        try await browse(.path, in: host)
        XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTextView }.first?.string, body,
                       "Changing the sidebar presentation must not replace the edited body")
    }

    func testMapLocalSupportsSelectingMultipleRulesThenReturningToSingleSelection() async throws {
        let model = isolatedModel()
        model.rules = (0..<3).map { index in
            var rule = DebugRule()
            rule.name = "Rule \(index)"
            rule.bodySource = .text
            return rule
        }
        let host = NSHostingController(rootView: RulesView(model: model, kind: .mapLocal))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        defer { window.contentViewController = nil }
        await layout(host)
        try await browse(.priority, in: host)
        let table = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTableView }.first)
        XCTAssertTrue(table.allowsMultipleSelection)
        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.selectedRowIndexes, IndexSet([0, 2]))
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))
        XCTAssertEqual(model.rules.count, 3)
    }

    func testLargeRuleListFiltersSelectionAndRecoversFromNoResults() async throws {
        for kind in DebugRuleKind.allCases {
            let model = isolatedModel()
            model.rules = (0..<200).map { index in
                var rule = DebugRule()
                rule.kind = kind.rawValue
                rule.name = "Scenario \(index)"
                rule.host = "api.test"
                rule.path = "/items/\(index)"
                rule.enabled = index.isMultiple(of: 2)
                rule.status = index == 199 ? 503 : 200
                return rule
            }
            let original = model.rules
            let host = NSHostingController(rootView: RulesView(model: model, kind: kind))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentViewController = host
            defer { window.contentViewController = nil }
            await layout(host)
            try await browse(.priority, in: host)
            let table = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTableView }.first)
            let search = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Name, host, path, method, status" })
            let filter = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSSegmentedControl }
                .first { $0.label(forSegment: 0) == "All" })
            XCTAssertEqual(table.numberOfRows, 200)
            if kind == .mapLocal {
                table.selectRowIndexes(IndexSet([0, 199]), byExtendingSelection: false)
                await layout(host)
                XCTAssertEqual(table.selectedRowIndexes, IndexSet([0, 199]))
            }
            setText("  /items/199  ", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 1)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
            let name = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Rule name" })
            XCTAssertEqual(name.stringValue, "Scenario 199", "Filtering must not leave the hidden rule open for editing")
            selectSegment(1, in: filter)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 0)
            XCTAssertFalse(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .contains { $0.placeholderString == "Rule name" })
            selectSegment(2, in: filter)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 1)
            setText("missing", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 0)
            selectSegment(0, in: filter)
            setText("", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 200)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
            XCTAssertEqual(model.rules, original, "Browsing must not change rule priority or enabled state")
        }
    }

    func testResponseTabsKeepDraftsAndProvideAResizableBodyWithLineNumbers() async throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let model = isolatedModel()
            var rule = DebugRule()
            rule.name = "Products - empty list"
            rule.host = "api.test"
            rule.path = "/v1/products"
            rule.bodySource = .text
            let original = #"{"items":[],"total":0,"id":12345678901234567890}"#
            model.rules = try model.ruleStore.prepareRules([rule], inlineBodies: [rule.id: original])
            let host = NSHostingController(rootView: RulesView(model: model, kind: .mapLocal))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentViewController = host
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(NSSize(width: 960, height: 680))
            defer { window.contentViewController = nil }
            await layout(host)
            let body = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? JSONPreviewContainer }
                .first { $0.textView.accessibilityLabel() == "Mock response body" })
            let status = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "HTTP status" })
            XCTAssertGreaterThanOrEqual(body.frame.height, 240, "Body must be available without scrolling past a matching form")
            XCTAssertNil(body.scrollView.enclosingScrollView, "The body must not be nested inside a scrolling form")
            XCTAssertGreaterThan(body.gutter.frame.width, 30)
            XCTAssertEqual(body.gutter.lineStarts, SyntaxTextEditor.lineStarts(in: body.textView.string))
            let compactHeight = body.frame.height
            window.setContentSize(NSSize(width: 1280, height: 900))
            await layout(host)
            XCTAssertGreaterThan(body.frame.height, compactHeight + 150)
            let tabs = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSSegmentedControl }
                .first { $0.label(forSegment: 0) == "Body" })
            let editor = body.textView
            XCTAssertEqual(editor.string, MessagePreview.prettyJSON(original))
            let edited = #"{"items":[{"name":"draft"}],"total":1}"#
            editor.insertText(edited, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            setText("503", in: status)
            selectSegment(1, in: tabs)
            await layout(host)
            let headers = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextView }
                .first { $0.accessibilityLabel() == "Mock response headers" })
            let newHeaders = "Content-Type: application/json\nX-Test: retained"
            headers.insertText(newHeaders, replacementRange: NSRange(location: 0, length: headers.string.utf16.count))
            XCTAssertFalse(descendants(of: host.view).compactMap { $0 as? NSTextView }
                .contains { $0.accessibilityLabel() == "Mock response body" })
            XCTAssertTrue(descendants(of: host.view).contains { $0 === status }, "Status must remain available on every tab")
            selectSegment(2, in: tabs)
            await layout(host)
            XCTAssertFalse(descendants(of: host.view).contains { $0 is JSONPreviewContainer })
            selectSegment(0, in: tabs)
            await layout(host)
            let reopened = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextView }
                .first { $0.accessibilityLabel() == "Mock response body" })
            XCTAssertEqual(reopened.string, edited, "Returning to Body must not reformat or discard the draft")
            for _ in 0..<100 {
                if model.rules.first?.status == 503 && model.rules.first?.headers == newHeaders { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let saved = try XCTUnwrap(model.rules.first)
            XCTAssertEqual(saved.status, 503)
            XCTAssertEqual(saved.headers, newHeaders)
            XCTAssertEqual(try model.ruleStore.readTextAsset(saved.file), edited)
        }
    }

    func testPathLeavesSupportSelectionAndModeChangesPreserveSelectedRuleIDs() async throws {
        for kind in DebugRuleKind.allCases {
            let model = isolatedModel()
            model.rules = (0..<3).map { index in
                var rule = DebugRule()
                rule.kind = kind.rawValue
                rule.name = "Case \(index)"
                rule.host = "api.test"
                rule.path = "/v1/items"
                rule.bodySource = kind == .mapLocal ? .text : nil
                return rule
            }
            let original = model.rules
            let host = NSHostingController(rootView: RulesView(model: model, kind: kind))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentViewController = host
            defer { window.contentViewController = nil }
            await layout(host)
            let table = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTableView }.first)
            XCTAssertEqual(table.numberOfRows, 5, "Host and compact route must contain three selectable cases")
            try clickDisclosure(in: table, row: 0)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 1, "The host disclosure must collapse its descendants")
            let key = "Reqnivo.Rules.\(kind.rawValue).\(model.ruleStore.root.path).collapsed"
            let hostID = try XCTUnwrap(RulePathTree.nodes(for: model.rules).first?.id)
            XCTAssertTrue(UserDefaults.standard.stringArray(forKey: key)?.contains(hostID) == true)
            XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Rule name" }?.stringValue, "Case 0")
            try clickDisclosure(in: table, row: 0)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 5)
            table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
            await layout(host)
            XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Rule name" }?.stringValue, "Case 0",
                           "A folder is not a rule and must not replace the current editor")
            if kind == .mapLocal {
                table.selectRowIndexes(IndexSet([2, 4]), byExtendingSelection: false)
                await layout(host)
                XCTAssertEqual(table.selectedRowIndexes, IndexSet([2, 4]))
                XCTAssertFalse(descendants(of: host.view).compactMap { $0 as? NSTextField }
                    .contains { $0.placeholderString == "Rule name" })
                try await browse(.priority, in: host)
                XCTAssertEqual(table.selectedRowIndexes, IndexSet([0, 2]))
                try await browse(.path, in: host)
                XCTAssertEqual(table.selectedRowIndexes, IndexSet([2, 4]))
            }
            table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
            await layout(host)
            XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Rule name" }?.stringValue, "Case 1")
            try await browse(.priority, in: host)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))
            try await browse(.path, in: host)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 3))
            XCTAssertEqual(model.rules, original, "Folder browsing must not reorder or save changes to rules")
        }
    }

    func testSearchRevealsCollapsedHostsWithoutOverwritingSavedDisclosureAndMode() async throws {
        for kind in DebugRuleKind.allCases {
            let model = isolatedModel()
            model.rules = (0..<200).map { index in
                var rule = DebugRule()
                rule.kind = kind.rawValue
                rule.name = "Case \(index)"
                rule.host = index < 199 ? "a.test" : "b.test"
                rule.path = "/v1/items/\(index)"
                return rule
            }
            let tree = RulePathTree.nodes(for: model.rules)
            let collapsed = tree.map(\.id)
            let key = "Reqnivo.Rules.\(kind.rawValue).\(model.ruleStore.root.path)"
            UserDefaults.standard.set(collapsed, forKey: key + ".collapsed")
            let host = NSHostingController(rootView: RulesView(model: model, kind: kind))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentViewController = host
            defer { window.contentViewController = nil }
            await layout(host)
            let table = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTableView }.first)
            XCTAssertEqual(table.numberOfRows, 2, "Reopening must keep manually collapsed hosts closed")
            let search = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Name, host, path, method, status" })
            setText("Case 198", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 2, "Search must reveal the matching leaf under its host")
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))
            XCTAssertEqual(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .first { $0.placeholderString == "Rule name" }?.stringValue, "Case 198")
            setText("", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 2)
            XCTAssertEqual(Set(UserDefaults.standard.stringArray(forKey: key + ".collapsed") ?? []), Set(collapsed))
            setText("no such case", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 0)
            setText("", in: search)
            await layout(host)
            XCTAssertEqual(table.numberOfRows, 2, "Clearing an unsuccessful search must also restore collapsed folders")
            XCTAssertEqual(Set(UserDefaults.standard.stringArray(forKey: key + ".collapsed") ?? []), Set(collapsed))
            try await browse(.priority, in: host)
            XCTAssertEqual(UserDefaults.standard.string(forKey: key + ".mode"), "Priority")
            window.contentViewController = nil
            let reopened = NSHostingController(rootView: RulesView(model: model, kind: kind))
            window.contentViewController = reopened
            await layout(reopened)
            let mode = try XCTUnwrap(descendants(of: reopened.view).compactMap { $0 as? NSSegmentedControl }
                .first { $0.label(forSegment: 0) == "Path" })
            XCTAssertEqual(mode.selectedSegment, 1)
            XCTAssertEqual(descendants(of: reopened.view).compactMap { $0 as? NSTableView }.first?.numberOfRows, 200)
            try await browse(.path, in: reopened)
            XCTAssertEqual(descendants(of: reopened.view).compactMap { $0 as? NSTableView }.first?.numberOfRows, 202)
            XCTAssertEqual(Set(UserDefaults.standard.stringArray(forKey: key + ".collapsed") ?? []),
                           Set(tree.dropFirst().map(\.id)), "Explicitly returning to Path must reveal the selected rule")
        }
    }

    func testEmptyRuleListFillsTheEditorRatherThanCollapsingAtTheBottom() async {
        for kind in DebugRuleKind.allCases {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                await checkLayout(kind: kind, rules: [], appearance: appearance)
            }
        }
    }

    func testPopulatedEditorsHaveRoomForTheRuleListAndFields() async {
        for kind in DebugRuleKind.allCases {
            var rule = DebugRule()
            rule.kind = kind.rawValue
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                await checkLayout(kind: kind, rules: [rule], appearance: appearance)
            }
        }
    }

    private func checkLayout(kind: DebugRuleKind, rules: [DebugRule], appearance: NSAppearance.Name) async {
        let model = isolatedModel()
        model.rules = rules
        let host = NSHostingController(rootView: RulesView(model: model, kind: kind))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(NSSize(width: 1040, height: 700))
        defer { window.contentViewController = nil }
        for _ in 0..<20 {
            host.view.layoutSubtreeIfNeeded()
            let tables = descendants(of: host.view).compactMap { $0 as? NSTableView }
            let editorLoaded = rules.isEmpty || descendants(of: host.view).compactMap { $0 as? NSTextField }
                .contains { $0.placeholderString == "Rule name" }
            if let list = tables.first, list.numberOfRows >= rules.count, editorLoaded { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        host.view.layoutSubtreeIfNeeded()
        let lists = descendants(of: host.view).compactMap { $0 as? NSScrollView }
        XCTAssertFalse(lists.isEmpty, "The rules list must be present even before adding a rule")
        XCTAssertGreaterThanOrEqual(lists.first?.frame.height ?? 0, 300,
                      "\(kind.title) list must fill the sheet; scroll heights: \(lists.map { $0.frame.height })")
        if !rules.isEmpty {
            XCTAssertTrue(descendants(of: host.view).compactMap { $0 as? NSTextField }
                .contains { $0.placeholderString == "Rule name" }, "The selected rule controls must be visible")
            if kind == .breakpoint {
                XCTAssertGreaterThanOrEqual(lists.count, 2, "The breakpoint matching form must be scrollable")
            }
            let tables = descendants(of: host.view).compactMap { $0 as? NSTableView }
            XCTAssertGreaterThanOrEqual(tables.first?.numberOfRows ?? 0, rules.count)
        }
    }

    private func isolatedModel() -> CaptureModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let previous = ProcessInfo.processInfo.environment["REQNIVO_DATA_DIR"]
        setenv("REQNIVO_DATA_DIR", root.path, 1)
        let model = CaptureModel()
        if let previous { setenv("REQNIVO_DATA_DIR", previous, 1) }
        else { unsetenv("REQNIVO_DATA_DIR") }
        addTeardownBlock {
            try? await Task.sleep(for: .milliseconds(1200))
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(root.path) {
                UserDefaults.standard.removeObject(forKey: key)
            }
            try? FileManager.default.removeItem(at: root)
        }
        return model
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func layout(_ host: NSHostingController<RulesView>) async {
        for _ in 0..<10 {
            host.view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func selectSegment(_ index: Int, in control: NSSegmentedControl) {
        control.selectedSegment = index
        control.sendAction(control.action, to: control.target)
    }

    private func browse(_ mode: RuleBrowseMode, in host: NSHostingController<RulesView>) async throws {
        let control = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? NSSegmentedControl }
            .first { $0.label(forSegment: 0) == "Path" })
        selectSegment(mode == .path ? 0 : 1, in: control)
        await layout(host)
    }

    private func clickDisclosure(in table: NSTableView, row: Int) throws {
        let rowView = try XCTUnwrap(table.rowView(atRow: row, makeIfNecessary: true))
        let button = try XCTUnwrap(descendants(of: rowView).compactMap { $0 as? NSButton }.first)
        button.performClick(nil)
    }

    private func setText(_ text: String, in field: NSTextField) {
        field.stringValue = text
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
    }
}
