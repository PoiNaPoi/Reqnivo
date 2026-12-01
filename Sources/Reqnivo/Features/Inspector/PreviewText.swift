import AppKit
import SwiftUI

struct PreviewText: NSViewRepresentable {
    let content: NSAttributedString
    var scrollsHorizontally = false
    var accessibilityLabel: String? = nil
    var folds: [JSONFoldRegion] = []
    var showsLineNumbers = false
    var collapsed: Binding<Set<Int>>? = nil
    var onRendered: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> JSONPreviewContainer {
        let container = JSONPreviewContainer(frame: .zero)
        let scroll = container.scrollView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        let view = container.textView
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.textContainerInset = NSSize(width: 12, height: 12)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.backgroundColor = .textBackgroundColor
        if let accessibilityLabel {
            view.setAccessibilityLabel(accessibilityLabel)
        }
        scroll.documentView = view
        let gutter = container.gutter
        gutter.onToggle = { [weak coordinator = context.coordinator] id in coordinator?.toggle(id) }
        context.coordinator.gutter = gutter
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak gutter] _ in
            gutter?.needsLayout = true
            gutter?.needsDisplay = true
        }
        return container
    }

    func updateNSView(_ view: JSONPreviewContainer, context: Context) {
        if let accessibilityLabel {
            view.textView.setAccessibilityLabel(accessibilityLabel)
        }
        context.coordinator.parent = self
        context.coordinator.update(view)
    }

    final class Coordinator {
        var parent: PreviewText
        weak var gutter: JSONFoldGutter?
        var observer: NSObjectProtocol?
        private var source: NSAttributedString?
        private var regions: [JSONFoldRegion] = []
        private var collapsed: Set<Int> = []

        init(parent: PreviewText) { self.parent = parent }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        func toggle(_ id: Int) {
            guard let binding = parent.collapsed else { return }
            var next = binding.wrappedValue
            if !next.insert(id).inserted { next.remove(id) }
            binding.wrappedValue = next
        }

        func update(_ container: JSONPreviewContainer) {
            let scroll = container.scrollView
            let textView = container.textView
            let horizontal = parent.scrollsHorizontally
            scroll.hasHorizontalScroller = horizontal
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = horizontal
            textView.autoresizingMask = horizontal ? [] : [.width]
            textView.textContainer?.widthTracksTextView = !horizontal
            textView.textContainer?.containerSize = NSSize(
                width: horizontal ? .greatestFiniteMagnitude : scroll.contentSize.width,
                height: .greatestFiniteMagnitude)
            let nextCollapsed = parent.collapsed?.wrappedValue ?? []
            let changedDocument = source?.isEqual(to: parent.content) != true
            guard changedDocument || regions != parent.folds || collapsed != nextCollapsed else {
                parent.onRendered?()
                return
            }
            source = parent.content
            regions = parent.folds
            collapsed = nextCollapsed
            let display = JSONFolding.display(parent.content, regions: regions, collapsed: collapsed)
            let position = scroll.contentView.bounds.origin
            textView.textStorage?.setAttributedString(display.content)
            textView.sizeToFit()
            if parent.showsLineNumbers {
                let starts = SyntaxTextEditor.lineStarts(in: display.content.string)
                var hidden = 0
                var next = 0
                let numbers = starts.enumerated().map { index, start in
                    while next < display.hiddenLines.count, display.hiddenLines[next].location < start {
                        hidden += display.hiddenLines[next].lines
                        next += 1
                    }
                    return index + hidden + 1
                }
                container.setFoldControls(display.controls, lineStarts: starts, lineNumbers: numbers)
            } else {
                container.setFoldControls(display.controls)
            }
            scroll.contentView.scroll(to: changedDocument ? .zero : position)
            scroll.reflectScrolledClipView(scroll.contentView)
            gutter?.needsLayout = true
            // Force glyph generation/layout so selection-to-render includes real text layout cost.
            if let manager = textView.layoutManager, let textContainer = textView.textContainer {
                manager.ensureLayout(for: textContainer)
            }
            parent.onRendered?()
        }
    }
}
