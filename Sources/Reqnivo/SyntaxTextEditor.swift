import AppKit
import SwiftUI

struct JSONDiagnostic: Equatable, Sendable {
    struct Location: Equatable, Sendable {
        let offset: Int
        let line: Int
        let column: Int
    }

    let message: String
    let location: Location?

    var summary: String {
        guard let location else { return "Invalid JSON: \(message)" }
        return "Invalid JSON at line \(location.line), column \(location.column): \(message)"
    }
}

struct SyntaxTextEditor: NSViewRepresentable {
    enum Syntax: Sendable { case json, headers }
    nonisolated static let maximumHighlightedCharacters = 256 * 1024

    @Binding var text: String
    let syntax: Syntax
    var accessibilityName = "Text editor"
    var command: Command?
    var onError: ((String?) -> Void)?
    var maximumFormattedBytes = RuleStore.maximumMockBytes

    struct Command: Equatable {
        enum Kind { case format, collapseAll, expandAll }
        let id = UUID()
        let kind: Kind
    }

    private struct Analysis: Sendable {
        let highlights: [MessagePreview.Highlight]
        let regions: [JSONFoldRegion]
        let lineStarts: [Int]
        let diagnostic: JSONDiagnostic?
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> JSONPreviewContainer {
        let storage = NSTextStorage()
        let manager = JSONEditorLayoutManager()
        storage.addLayoutManager(manager)
        let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(textContainer)
        let view = JSONEditorTextView(frame: .zero, textContainer: textContainer)
        let container = JSONPreviewContainer(textView: view)
        view.editorContainer = container
        let scroll = container.scrollView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textColor = .labelColor
        view.backgroundColor = .textBackgroundColor
        view.textContainerInset = NSSize(width: 8, height: 8)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.autoresizingMask = []
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.delegate = context.coordinator
        view.setAccessibilityLabel(accessibilityName)
        scroll.documentView = view
        container.gutter.onToggle = { [weak view] id in view?.toggleFold(id) }
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak gutter = container.gutter] _ in
            gutter?.needsLayout = true
            gutter?.needsDisplay = true
        }
        context.coordinator.sync(view)
        return container
    }

    func updateNSView(_ container: JSONPreviewContainer, context: Context) {
        context.coordinator.parent = self
        guard let view = container.textView as? JSONEditorTextView else { return }
        view.setAccessibilityLabel(accessibilityName)
        context.coordinator.sync(view)
    }

    nonisolated static func highlightingPrefix(_ text: String) -> String {
        let source = text as NSString
        var length = min(source.length, maximumHighlightedCharacters)
        if length > 0, length < source.length {
            let boundary = source.rangeOfComposedCharacterSequence(at: length - 1)
            if NSMaxRange(boundary) > length { length = boundary.location }
        }
        return source.substring(to: length)
    }

    nonisolated static func highlight(_ text: String, syntax: Syntax) -> [MessagePreview.Highlight] {
        let prefix = highlightingPrefix(text)
        switch syntax {
        case .json: return MessagePreview.jsonHighlights(prefix)
        case .headers: return MessagePreview.headerHighlights(prefix)
        }
    }

    nonisolated static func lineStarts(in text: String) -> [Int] {
        var starts = [0]
        var previous: UInt16 = 0
        for (offset, unit) in text.utf16.enumerated() {
            if unit == 10, previous == 13 { starts[starts.count - 1] = offset + 1 }
            else if unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029 { starts.append(offset + 1) }
            previous = unit
        }
        return starts
    }

    nonisolated static func validationIssue(in text: String) -> JSONDiagnostic? {
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        let data = Data(text.utf8)
        do {
            _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            let failure = error as NSError
            let message = (failure.userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)
                .replacingOccurrences(of: "\\s+around line [0-9]+, column [0-9]+\\.?$", with: "", options: .regularExpression)
            // Foundation reports byte offsets; the editor and gutter use UTF-16.
            let offset = (failure.userInfo["NSJSONSerializationErrorIndex"] as? Int).flatMap { byteOffset -> Int? in
                guard (0...data.count).contains(byteOffset) else { return nil }
                return String(decoding: data.prefix(byteOffset), as: UTF8.self).utf16.count
            }
            return diagnostic(message, at: offset, in: text)
        }
        // Foundation accepts trailing commas, but they are not valid JSON.
        var quoted = false
        var escaped = false
        var previous: (unit: UInt16, offset: Int)?
        for (offset, unit) in text.utf16.enumerated() {
            if quoted {
                if escaped { escaped = false }
                else if unit == 92 { escaped = true }
                else if unit == 34 { quoted = false }
                continue
            }
            if [UInt16(32), 9, 10, 13].contains(unit) { continue }
            if (unit == 125 || unit == 93), let previous, previous.unit == 44 {
                return diagnostic("Remove the trailing comma before the closing bracket.", at: previous.offset, in: text)
            }
            if unit == 34 { quoted = true }
            previous = (unit, offset)
        }
        return nil
    }

    nonisolated private static func diagnostic(_ message: String, at offset: Int?, in text: String) -> JSONDiagnostic {
        let location = offset.map { offset in
            let bounded = min(offset, text.utf16.count)
            let starts = lineStarts(in: text)
            let line = starts.lastIndex(where: { $0 <= bounded }) ?? 0
            return JSONDiagnostic.Location(offset: bounded, line: line + 1, column: bounded - starts[line] + 1)
        }
        return JSONDiagnostic(message: message, location: location)
    }

    nonisolated private static func analyze(_ text: String, syntax: Syntax) -> Analysis {
        Analysis(highlights: highlight(text, syntax: syntax),
                 regions: syntax == .json ? JSONFolding.regions(in: text) : [],
                 lineStarts: syntax == .json ? lineStarts(in: text) : [],
                 diagnostic: syntax == .json ? validationIssue(in: text) : nil)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SyntaxTextEditor
        private var highlightTask: Task<Void, Never>?
        private var lastSyntax: Syntax?
        private var lastCommandID: UUID?
        var observer: NSObjectProtocol?

        init(parent: SyntaxTextEditor) { self.parent = parent }
        deinit {
            highlightTask?.cancel()
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func sync(_ view: JSONEditorTextView) {
            view.jsonEditingEnabled = parent.syntax == .json
            let changed = view.string != parent.text
            if changed, !view.hasMarkedText() {
                view.prepareForEditing()
                view.string = parent.text
                view.sizeToFit()
                view.undoManager?.removeAllActions()
            }
            if changed || lastSyntax != parent.syntax {
                lastSyntax = parent.syntax
                scheduleHighlight(view)
            }
            if let command = parent.command, lastCommandID != command.id {
                lastCommandID = command.id
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view else { return }
                    do {
                        switch command.kind {
                        case .format: try view.formatJSON(maximumBytes: self.parent.maximumFormattedBytes)
                        case .collapseAll: view.collapseAll()
                        case .expandAll: view.expandAll()
                        }
                        self.parent.onError?(nil)
                    } catch { self.parent.onError?(error.localizedDescription) }
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? JSONEditorTextView else { return }
            parent.text = view.string
            scheduleHighlight(view)
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                      replacementString: String?) -> Bool {
            (textView as? JSONEditorTextView)?.prepareForEditing(in: affectedCharRange)
            return true
        }

        private func scheduleHighlight(_ view: JSONEditorTextView) {
            highlightTask?.cancel()
            view.updateEditingStructure()
            view.beginValidation()
            let syntax = parent.syntax
            highlightTask = Task { @MainActor [weak view] in
                do { try await Task.sleep(for: .milliseconds(150)) }
                catch { return }
                guard !Task.isCancelled, let view, !view.hasMarkedText() else { return }
                let snapshot = view.string
                let analysis = await Task.detached(priority: .userInitiated) {
                    SyntaxTextEditor.analyze(snapshot, syntax: syntax)
                }.value
                guard !Task.isCancelled, view.string == snapshot, !view.hasMarkedText(),
                      let layout = view.layoutManager else { return }
                let range = NSRange(location: 0, length: (snapshot as NSString).length)
                layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
                for highlight in analysis.highlights {
                    layout.addTemporaryAttribute(.foregroundColor, value: highlight.color.nsColor,
                                                 forCharacterRange: highlight.range)
                }
                view.updateStructure(regions: analysis.regions, lineStarts: analysis.lineStarts)
                view.updateValidation(analysis.diagnostic)
                view.editorContainer?.layoutSubtreeIfNeeded()
            }
        }
    }
}
