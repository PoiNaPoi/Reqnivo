import AppKit
import SwiftUI
import XCTest
@testable import Reqnivo

@MainActor
final class SyntaxTextEditorTests: XCTestCase {
    func testFoldButtonsRemainVisibleDuringTypingBeforeDelayedAnalysis() async throws {
        var text = "{\n  \"value\": \"text\",\n  \"nested\": {\n    \"next\": 2\n  }\n}"
        let host = NSHostingController(rootView: SyntaxTextEditor(
            text: Binding(get: { text }, set: { text = $0 }), syntax: .json))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first as? JSONEditorTextView)
        let gutter = try XCTUnwrap(editor.editorContainer?.gutter)
        let rootButton = try XCTUnwrap(gutter.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 0 })
        let iconRect = NSRect(x: 0, y: 0, width: 24, height: gutter.bounds.height)
        let originalIcons = try pixels(in: iconRect, of: gutter)
        for character in ["a", "b", "c"] {
            let value = (editor.string as NSString).range(of: "text")
            editor.insertText(character, replacementRange: NSRange(location: NSMaxRange(value), length: 0))
            host.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(gutter.controls.count, 2, "Existing fold controls must not disappear during analysis")
            XCTAssertTrue(gutter.subviews.contains { $0 === rootButton },
                          "Typing must not remove and recreate the root fold button")
            XCTAssertEqual(editor.regions, JSONFolding.regions(in: text),
                           "Fold anchors must follow edits before the delayed parse")
            XCTAssertEqual(try pixels(in: iconRect, of: gutter), originalIcons,
                           "Fold icons must stay drawn while typing within a line")
        }
        editor.breakUndoCoalescing()
        editor.insertText("\n", replacementRange: NSRange(location: (text as NSString).range(of: "  \"nested\"").location, length: 0))
        host.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.regions, JSONFolding.regions(in: text), "Newlines must move fold anchors immediately")
        editor.breakUndoCoalescing()
        editor.undoManager?.undo()
        host.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.regions, JSONFolding.regions(in: text), "Undo must restore the correct fold anchors")
        let nested = try XCTUnwrap(gutter.subviews.compactMap { $0 as? NSButton }.first { $0.tag != 0 })
        let beforeFolding = text
        nested.performClick(nil)
        XCTAssertEqual(editor.collapsed, [nested.tag], "Fold controls must work even before delayed analysis finishes")
        XCTAssertEqual(editor.string, beforeFolding)
        editor.expandAll()
        editor.insertText("\"", replacementRange: NSRange(location: 1, length: 0))
        let malformed = text
        rootButton.performClick(nil)
        XCTAssertTrue(editor.collapsed.isEmpty, "A pending control must not fold stale ranges after a structural edit")
        XCTAssertEqual(editor.regions, JSONFolding.regions(in: text))
        XCTAssertEqual(editor.string, malformed)
    }

    func testLineNumbersRemainDrawnDuringTypingBeforeDelayedAnalysis() async throws {
        var text = "{\n  \"value\": \"text\",\n  \"next\": 2\n}"
        let host = NSHostingController(rootView: SyntaxTextEditor(
            text: Binding(get: { text }, set: { text = $0 }), syntax: .json))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first as? JSONEditorTextView)
        let gutter = try XCTUnwrap(editor.editorContainer?.gutter)
        let numberRect = NSRect(x: gutter.bounds.maxX - 30, y: 0, width: 30, height: gutter.bounds.height)
        let originalNumbers = try pixels(in: numberRect, of: gutter)
        for character in ["a", "b", "c"] {
            let value = (editor.string as NSString).range(of: "text")
            editor.insertText(character, replacementRange: NSRange(location: NSMaxRange(value), length: 0))
            host.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(gutter.lineStarts, SyntaxTextEditor.lineStarts(in: text),
                           "Line offsets must update in the same edit, not after the analysis debounce")
            XCTAssertEqual(try pixels(in: numberRect, of: gutter), originalNumbers,
                           "Typing within a line must not make subsequent line numbers disappear")
        }
    }

    func testJSONValidationReportsTheOriginalUnicodeLineAndColumnAndRejectsTrailingCommas() throws {
        let text = "{\r\n  \"name\": \"สวัสดี 😀\",\r\n  \"next\": ]\r\n}"
        let issue = try XCTUnwrap(SyntaxTextEditor.validationIssue(in: text))
        XCTAssertEqual(issue.location?.offset, (text as NSString).range(of: "]").location)
        XCTAssertEqual(issue.location?.line, 3)
        XCTAssertEqual(issue.location?.column, 11)
        for invalid in ["{\n  \"x\": 1,\n}", "[\n  1,\n]"] {
            let trailing = try XCTUnwrap(SyntaxTextEditor.validationIssue(in: invalid))
            XCTAssertEqual(trailing.location?.line, 2)
            XCTAssertEqual(trailing.location?.offset, (invalid as NSString).range(of: ",").location)
            XCTAssertTrue(trailing.message.contains("trailing comma"))
        }
        let missingComma = "{\n  \"a\": 1\n  \"b\": 2\n}"
        XCTAssertEqual(SyntaxTextEditor.validationIssue(in: missingComma)?.location?.line, 3)
        XCTAssertNotNil(SyntaxTextEditor.validationIssue(in: #"{"x":"bad\q"}"#))
        XCTAssertNotNil(SyntaxTextEditor.validationIssue(in: "{\n  \"x\":"))
        for valid in [
            "", " \r\n\t", #"{"id":123456789012345678901234567890,"decimal":1.2300e+04}"#,
            #"{"text":"comma,} and quote\"","nested":[true,false,null]}"#, #""string fragment""#, "123"
        ] {
            XCTAssertNil(SyntaxTextEditor.validationIssue(in: valid), valid)
        }
    }

    func testLiveJSONValidationHighlightsTheErrorLineAndClearsItWithoutChangingTheDraft() async throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            var text = "{\n  \"name\": \"สวัสดี 😀\",\n  \"next\": ]\n}"
            let host = NSHostingController(rootView: SyntaxTextEditor(
                text: Binding(get: { text }, set: { text = $0 }), syntax: .json))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentViewController = host
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(NSSize(width: 500, height: 300))
            defer { window.contentViewController = nil }
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutSubtreeIfNeeded()
            let editor = try XCTUnwrap(textViews(in: host.view).first as? JSONEditorTextView)
            let container = try XCTUnwrap(editor.editorContainer)
            XCTAssertEqual(editor.validationIssue?.location?.line, 3)
            XCTAssertEqual(container.gutter.errorLine, 3)
            XCTAssertTrue(container.validationLabel.stringValue.contains("line 3, column 11"))
            XCTAssertEqual(editor.accessibilityHelp(), editor.validationIssue?.summary)
            let invalid = text
            XCTAssertEqual(editor.string, invalid, "Validation must not rewrite a deliberately malformed mock body")
            func lineColor() throws -> NSColor {
                let manager = try XCTUnwrap(editor.layoutManager)
                manager.ensureLayout(for: try XCTUnwrap(editor.textContainer))
                let lineStart = SyntaxTextEditor.lineStarts(in: editor.string)[2]
                let glyph = manager.glyphIndexForCharacter(at: lineStart)
                let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let rect = NSRect(x: editor.visibleRect.maxX - 40,
                                  y: fragment.midY + editor.textContainerOrigin.y, width: 1, height: 1)
                let bitmap = try XCTUnwrap(editor.bitmapImageRepForCachingDisplay(in: rect))
                editor.cacheDisplay(in: rect, to: bitmap)
                return try XCTUnwrap(bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
            }
            let errorColor = try lineColor()
            XCTAssertGreaterThan(errorColor.redComponent, errorColor.greenComponent + 0.03,
                                 "The entire invalid line must have a visible red tint in \(appearance)")
            window.makeFirstResponder(editor)
            editor.insertText("2", replacementRange: (editor.string as NSString).range(of: "]"))
            let selection = editor.selectedRange()
            try await Task.sleep(for: .milliseconds(350))
            host.view.layoutSubtreeIfNeeded()
            XCTAssertNil(editor.validationIssue)
            XCTAssertNil(container.gutter.errorLine)
            XCTAssertEqual(container.validationLabel.stringValue, "Valid JSON")
            XCTAssertEqual(editor.selectedRange(), selection)
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertEqual(editor.string, text)
            let validColor = try lineColor()
            XCTAssertEqual(validColor.redComponent, validColor.greenComponent, accuracy: 0.02)
            editor.undoManager?.undo()
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertEqual(text, invalid)
            XCTAssertEqual(editor.validationIssue?.location?.line, 3)
            host.rootView = SyntaxTextEditor(text: Binding(get: { text }, set: { text = $0 }), syntax: .headers)
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertTrue(textViews(in: host.view).first === editor)
            XCTAssertNil(editor.validationIssue)
            XCTAssertNil(container.gutter.errorLine)
            XCTAssertTrue(container.validationLabel.isHidden, "Headers must not be validated as JSON")
        }
    }

    func testLongHeadersAndBodyScrollHorizontallyWithoutWrappingAfterEditing() async throws {
        for syntax in [SyntaxTextEditor.Syntax.headers, .json] {
            let value = String(repeating: "ข้อความยาว https://example.test/path/ ", count: 40)
            var text = syntax == .headers ? "X-Long: \(value)\nX-Next: value" : "{\n  \"value\": \"\(value)\"\n}"
            let original = text
            let host = NSHostingController(rootView: SyntaxTextEditor(
                text: Binding(get: { text }, set: { text = $0 }), syntax: syntax))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentViewController = host
            window.setContentSize(NSSize(width: 500, height: 300))
            defer { window.contentViewController = nil }
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            let editor = try XCTUnwrap(textViews(in: host.view).first)
            let scroll = try XCTUnwrap(editor.enclosingScrollView)
            let manager = try XCTUnwrap(editor.layoutManager)
            let container = try XCTUnwrap(editor.textContainer)
            window.makeFirstResponder(editor)
            for edited in [false, true] {
                if edited {
                    editor.insertText(value, replacementRange: NSRange(location: (editor.string as NSString).range(of: value).location, length: 0))
                    try await Task.sleep(for: .milliseconds(350))
                    window.setContentSize(NSSize(width: 350, height: 300))
                }
                host.view.layoutSubtreeIfNeeded()
                manager.ensureLayout(for: container)
                let source = editor.string as NSString
                let line = source.lineRange(for: source.range(of: "ข้อความยาว"))
                let first = manager.glyphIndexForCharacter(at: line.location)
                let last = manager.glyphIndexForCharacter(at: NSMaxRange(line) - 2)
                XCTAssertEqual(manager.lineFragmentRect(forGlyphAt: first, effectiveRange: nil).minY,
                               manager.lineFragmentRect(forGlyphAt: last, effectiveRange: nil).minY)
                XCTAssertGreaterThan(editor.frame.width, scroll.contentSize.width)
                scroll.contentView.scroll(to: NSPoint(x: 200, y: 0))
                scroll.reflectScrolledClipView(scroll.contentView)
                XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
                XCTAssertEqual(editor.string, text)
                if !edited { XCTAssertEqual(text, original) }
            }
        }
    }

    func testHeadersScrollInsideTheResponseEditor() async throws {
        try await checkResponseEditorScrolling(syntax: .headers)
    }

    func testBodyScrollsInsideTheResponseEditor() async throws {
        try await checkResponseEditorScrolling(syntax: .json)
    }

    private func checkResponseEditorScrolling(syntax: SyntaxTextEditor.Syntax) async throws {
        let text = syntax == .headers
            ? (0..<100).map { "X-Header-\($0): value" }.joined(separator: "\n")
            : "[\n" + (0..<100).map { "  \($0)" }.joined(separator: ",\n") + "\n]"
        let host = NSHostingController(rootView: ScrollView {
            VStack {
                Text("Response")
                SyntaxTextEditor(text: .constant(text), syntax: syntax).frame(height: 120)
                Color.clear.frame(height: 600)
            }
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first)
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        let outerScroll = try XCTUnwrap(scroll.enclosingScrollView)
        XCTAssertGreaterThan(scroll.contentSize.height, 0)
        XCTAssertGreaterThan(editor.frame.height, scroll.contentSize.height,
                             "Long response content must extend beyond the editor viewport")
        let outerOrigin = outerScroll.contentView.bounds.origin
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                         wheelCount: 1, wheel1: -80, wheel2: 0, wheel3: 0))
        let wheel = try XCTUnwrap(NSEvent(cgEvent: event))
        XCTAssertLessThan(wheel.scrollingDeltaY, 0)
        editor.scrollWheel(with: wheel)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0,
                             "Scrolling over the response must move its own content")
        XCTAssertEqual(outerScroll.contentView.bounds.origin, outerOrigin,
                       "Scrolling inside the editor must not move the surrounding form")
        XCTAssertEqual(editor.string, text)
    }

    func testRawHeadersRetainWhitespaceDuplicatesInvalidLinesAndLineEndings() {
        let text = "Content-Type: application/json\r\nSet-Cookie: a=1\r\n\r\nSet-Cookie: b=2\nunfinished\nX-URL: https://fixture.test/a:b"
        let styled = MessagePreview.highlightedHeaderText(text)
        XCTAssertEqual(SyntaxTextEditor.highlight(text, syntax: .headers), MessagePreview.headerHighlights(text))
        XCTAssertEqual(styled.string, text)
        func color(_ token: String) -> NSColor? {
            styled.attribute(.foregroundColor, at: (text as NSString).range(of: token).location,
                             effectiveRange: nil) as? NSColor
        }
        XCTAssertEqual(color("Content-Type"), .systemBlue)
        XCTAssertEqual(color("application/json"), .systemGreen)
        XCTAssertEqual(color("b=2"), .systemGreen)
        XCTAssertEqual(color("https://fixture.test/a:b"), .systemGreen)
        XCTAssertEqual(color("unfinished"), .labelColor)
    }

    func testJSONEditorUsesInspectorColorsWithoutReformattingOrRounding() {
        let text = "  " + #"{"id":123456789012345678901234567890,"s":"\u0e01","n":-0.0012300e+04,"b":true,"a":null}"# + "\n"
        let expected = MessagePreview.jsonHighlights(text)
        let actual = SyntaxTextEditor.highlight(text, syntax: .json)
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(SyntaxTextEditor.highlightingPrefix(text), text)
        XCTAssertEqual(SyntaxTextEditor.highlightingPrefix(#"{"unfinished": "#), #"{"unfinished": "#)
    }

    func testHighlightBudgetDoesNotSplitSurrogatePairsOrCombiningSequences() {
        let limit = SyntaxTextEditor.maximumHighlightedCharacters
        for suffix in ["👋", "e\u{301}"] {
            let text = String(repeating: " ", count: limit - 1) + suffix + String(repeating: "x", count: limit)
            let prefix = SyntaxTextEditor.highlightingPrefix(text)
            XCTAssertLessThanOrEqual(prefix.utf16.count, limit)
            XCTAssertEqual(prefix, String(repeating: " ", count: limit - 1))
        }
    }

    func testLongOrUnfinishedJSONStringsStayStringColoredAtTheHighlightBoundary() throws {
        let prefix = "{\"message\":\""
        let text = prefix + String(repeating: "x", count: SyntaxTextEditor.maximumHighlightedCharacters)
        let highlights = SyntaxTextEditor.highlight(text, syntax: .json)
        let value = try XCTUnwrap(highlights.last)
        XCTAssertEqual(value.color, .green)
        XCTAssertEqual(value.range.location, prefix.utf16.count - 1)
        XCTAssertEqual(NSMaxRange(value.range), SyntaxTextEditor.maximumHighlightedCharacters)
    }

    func testNativeEditingHighlightsWithoutChangingSelectionUndoOrBoundText() async throws {
        var text = #"{"key":"original","id":12345678901234567890}"#
        let binding = Binding(get: { text }, set: { text = $0 })
        let host = NSHostingController(rootView: SyntaxTextEditor(text: binding, syntax: .json))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first)
        XCTAssertGreaterThan(editor.bounds.width, 100)
        window.makeFirstResponder(editor)
        let original = text
        let range = (text as NSString).range(of: "original")
        editor.insertText("edited", replacementRange: range)
        editor.breakUndoCoalescing()
        let selection = editor.selectedRange()
        XCTAssertTrue(text.contains("edited"))
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(editor.string, text)
        XCTAssertEqual(editor.selectedRange(), selection)
        let key = (text as NSString).range(of: "\"key\"").location
        XCTAssertEqual(editor.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: key,
                                                                effectiveRange: nil) as? NSColor, .systemPurple)
        let undo = try XCTUnwrap(editor.undoManager)
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(editor.string, original)
        XCTAssertEqual(text, original)
        undo.redo()
        XCTAssertTrue(editor.string.contains("edited"))
        XCTAssertEqual(editor.string, text)
        editor.setMarkedText("composing", selectedRange: NSRange(location: 4, length: 0),
                             replacementRange: (text as NSString).range(of: "edited"))
        XCTAssertTrue(editor.hasMarkedText())
        let composing = editor.string
        let composingSelection = editor.selectedRange()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(editor.string, composing)
        XCTAssertEqual(editor.selectedRange(), composingSelection)
        editor.insertText("committed", replacementRange: editor.markedRange())
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertTrue(editor.string.contains("committed"))
        XCTAssertEqual(editor.string, text)
    }

    func testNativeJSONFoldingChangesLayoutWithoutChangingTheEditableBody() async throws {
        var text = try XCTUnwrap(MessagePreview.prettyJSON(#"{"items":[{"id":12345678901234567890},{"id":2}],"ok":true}"#))
        let original = text
        let host = NSHostingController(rootView: SyntaxTextEditor(
            text: Binding(get: { text }, set: { text = $0 }), syntax: .json))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        try await Task.sleep(for: .milliseconds(350))
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first)
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        layout.ensureLayout(for: container)
        let fullHeight = layout.usedRect(for: container).height
        func buttons(_ view: NSView) -> [NSButton] {
            view.subviews.flatMap { child in (child as? NSButton).map { [$0] } ?? buttons(child) }
        }
        let collapse = try XCTUnwrap(buttons(host.view).first { $0.toolTip == "Collapse JSON at line 1" })
        collapse.performClick(nil)
        layout.ensureLayout(for: container)
        let folding = try XCTUnwrap(layout as? JSONEditorLayoutManager)
        XCTAssertTrue(layout.delegate === folding)
        XCTAssertFalse(folding.hiddenRanges.isEmpty)
        let hiddenGlyph = layout.glyphIndexForCharacter(at: (original as NSString).range(of: "\"items\"").location)
        XCTAssertTrue(layout.propertyForGlyph(at: hiddenGlyph).contains(.null))
        XCTAssertLessThan(layout.usedRect(for: container).height, fullHeight / 2)
        XCTAssertEqual(editor.string, original)
        XCTAssertEqual(text, original)
        host.view.layoutSubtreeIfNeeded()
        let expand = try XCTUnwrap(buttons(host.view).first { $0.toolTip == "Expand JSON at line 1" })
        expand.performClick(nil)
        layout.ensureLayout(for: container)
        XCTAssertEqual(layout.usedRect(for: container).height, fullHeight, accuracy: 1)
        XCTAssertEqual(editor.string, original)
        let gutter = try XCTUnwrap((editor as? JSONEditorTextView)?.editorContainer?.gutter)
        XCTAssertEqual(gutter.lineStarts.count, original.components(separatedBy: "\n").count)
        XCTAssertGreaterThanOrEqual(gutter.frame.width, 64)
        let child = try XCTUnwrap((editor as? JSONEditorTextView)?.regions.dropFirst().first)
        let jsonEditor = try XCTUnwrap(editor as? JSONEditorTextView)
        jsonEditor.toggleFold(child.opening)
        jsonEditor.toggleFold(0)
        jsonEditor.toggleFold(0)
        XCTAssertEqual(jsonEditor.collapsed, [child.opening], "Child fold survives collapsing its parent")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        editor.setSelectedRange(NSRange(location: 0, length: original.utf16.count))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: original.utf16.count))
        XCTAssertTrue(editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes))
        XCTAssertEqual(pasteboard.string(forType: .string), original)
        window.makeFirstResponder(editor)
        editor.insertText("false", replacementRange: (original as NSString).range(of: "true"))
        XCTAssertTrue(jsonEditor.collapsed.isEmpty, "Editing unfolds the document without replacing hidden content")
        XCTAssertEqual(text, original.replacingOccurrences(of: "true", with: "false"))
        editor.undoManager?.undo()
        XCTAssertEqual(text, original)
    }

    func testFormatCommandIsUndoableAndReportsInvalidJSONWithoutChangingIt() async throws {
        var text = #"{"id":123456789012345678901234567890,"value":1.2300e+04}"#
        let original = text
        let binding = Binding(get: { text }, set: { text = $0 })
        let host = NSHostingController(rootView: SyntaxTextEditor(text: binding, syntax: .json))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first)
        window.makeFirstResponder(editor)
        var error: String? = "pending"
        host.rootView = SyntaxTextEditor(text: binding, syntax: .json, command: .init(kind: .format),
                                         onError: { error = $0 })
        for _ in 0..<50 {
            if error == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(error)
        XCTAssertEqual(text, MessagePreview.prettyJSON(original))
        XCTAssertTrue(editor === textViews(in: host.view).first)
        let undo = try XCTUnwrap(editor.undoManager)
        undo.undo()
        XCTAssertEqual(text, original)
        let invalid = #"{"unfinished": ]"#
        editor.insertText(invalid, replacementRange: NSRange(location: 0, length: text.utf16.count))
        host.rootView = SyntaxTextEditor(text: binding, syntax: .json, command: .init(kind: .format),
                                         onError: { error = $0 })
        for _ in 0..<50 {
            if error != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(error?.contains("Invalid JSON") == true)
        XCTAssertEqual(text, invalid)
        XCTAssertEqual(editor.string, invalid)
    }

    func testJSONNewlineTabAndBacktabUseTwoSpaceIndentation() async throws {
        var text = "{}"
        let host = NSHostingController(rootView: SyntaxTextEditor(
            text: Binding(get: { text }, set: { text = $0 }), syntax: .json))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: 500, height: 300))
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(textViews(in: host.view).first)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.insertNewline(nil)
        XCTAssertEqual(text, "{\n  \n}")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 4, length: 0))
        editor.insertTab(nil)
        XCTAssertEqual(text, "{\n    \n}")
        editor.insertBacktab(nil)
        XCTAssertEqual(text, "{\n  \n}")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 4, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: text.utf16.count))
        editor.insertTab(nil)
        XCTAssertEqual(text, "  {\n    \n  }")
        editor.insertBacktab(nil)
        XCTAssertEqual(text, "{\n  \n}")
        XCTAssertEqual(SyntaxTextEditor.lineStarts(in: "😀\r\nnext\rend\n"), [0, 4, 9, 13])
    }

    private func textViews(in view: NSView) -> [NSTextView] {
        view.subviews.flatMap { child in
            (child as? NSTextView).map { [$0] } ?? textViews(in: child)
        }
    }

    private func pixels(in rect: NSRect, of view: NSView) throws -> Data {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: bitmap)
        return Data(bytes: try XCTUnwrap(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
    }
}
