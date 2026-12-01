import AppKit
import SwiftUI

struct InspectorView: View {
    let detail: InspectorDetail?
    let loading: Bool
    var messagesStacked = false
    var onRendered: (String) -> Void = { _ in }
    var autosaveName = "Reqnivo.Messages"
    var onSideBySide: () -> Void = {}
    @State private var balanceRevision = 0
    @State private var requestSection = 1
    @State private var responseSection = 1
    @State private var requestFoldedBody: String?
    @State private var requestCollapsed: Set<Int> = []
    @State private var responseFoldedBody: String?
    @State private var responseCollapsed: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let content = detail {
                let flowDetail = content.flow
                HStack {
                    if let number = flowDetail.summary.number {
                        Text("#\(number)").font(.caption.monospaced()).foregroundStyle(.secondary).help(flowDetail.summary.id)
                    }
                    Text(flowDetail.summary.method)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color(nsColor: WorkspaceStyle.workspace), in: RoundedRectangle(cornerRadius: 4))
                    Text(flowDetail.summary.url).font(.caption.monospaced()).lineLimit(1).textSelection(.enabled)
                        .help(flowDetail.summary.url).layoutPriority(-1)
                    Spacer()
                    ZStack {
                        if loading { ProgressView().controlSize(.mini) }
                    }.frame(width: 12, height: 12).help("Loading selected request…")
                    if let status = flowDetail.summary.status {
                        Text(String(status)).font(.caption.bold().monospacedDigit())
                            .foregroundStyle(Color(nsColor: status >= 400 ? WorkspaceStyle.error : WorkspaceStyle.success))
                    }
                    Button("Split Evenly") {
                        onSideBySide()
                        balanceRevision += 1
                    }
                    .controlSize(.small)
                    .help("Arrange Request and Response side by side with equal widths")
                    .accessibilityLabel("Equal request and response widths")
                }.padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundStyle(Color(nsColor: WorkspaceStyle.textPrimary))
                    .background(Color(nsColor: WorkspaceStyle.panel))
                Divider()
                WorkspaceSplit(vertical: !messagesStacked, autosaveName: autosaveName,
                               firstMinimum: messagesStacked ? 100 : 170,
                               secondMinimum: messagesStacked ? 100 : 170,
                               balanceRevision: balanceRevision) {
                    MessagePane(title: "Request", message: flowDetail.request,
                                presentation: content.request, loading: loading, placeholder: "No request body",
                                onRendered: { onRendered(flowDetail.summary.id) },
                                section: $requestSection, foldedBody: $requestFoldedBody, collapsedRegions: $requestCollapsed)
                } second: {
                    MessagePane(title: "Response", message: flowDetail.response,
                                presentation: content.response, loading: loading,
                                placeholder: flowDetail.summary.error ?? "Waiting for response…",
                                onRendered: { onRendered(flowDetail.summary.id) },
                                section: $responseSection, foldedBody: $responseFoldedBody, collapsedRegions: $responseCollapsed)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Inspect a request", systemImage: "doc.text.magnifyingglass",
                                       description: Text("Select a row to view request and response."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }
}

private struct MessagePane: View {
    let title: String
    let message: FlowMessage?
    let presentation: MessagePresentation?
    let loading: Bool
    let placeholder: String
    var onRendered: () -> Void = {}
    @Binding var section: Int
    @State private var copied = false
    @Binding var foldedBody: String?
    @Binding var collapsedRegions: Set<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    guard let presentation else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(presentation.copyText, forType: .string)
                    copied = true
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(copied ? "Copied" : copyLabel, systemImage: copied ? "checkmark" : "doc.on.doc").fixedSize()
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                }
                .controlSize(.small)
                .disabled(loading || presentation?.copyText.isEmpty != false || message?.streamed == true)
                .help(copied ? "Copied" : "\(copyLabel) as plain text")
                .accessibilityLabel("Copy \(title.lowercased()) body")
                .accessibilityValue(copied ? "Copied" : "")
            }.foregroundStyle(Color(nsColor: WorkspaceStyle.textPrimary))
                .padding(.horizontal, 12).padding(.vertical, 8)
            Picker("\(title) content", selection: $section) {
                Text("Headers").tag(0)
                Text(presentation?.isJSON == true ? "JSON" : "Body").tag(1)
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 12).padding(.bottom, 8)
            Divider()
            if let message, let presentation {
                if section == 1 && (message.truncated || message.streamed) {
                    Label(message.streamed ? "Streamed body · preview unavailable" : "Preview limited to 256 KiB · incomplete body",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary).padding(8)
                }
                if section == 1 && message.body.isEmpty && !message.streamed {
                    Text(title == "Request" ? "No request body" : "No response body")
                        .font(.callout).foregroundStyle(.secondary).padding(12)
                    Spacer()
                } else {
                    PreviewText(content: section == 0 ? presentation.headers : presentation.body,
                                scrollsHorizontally: true,
                                accessibilityLabel: "\(title) \(section == 0 ? "headers" : "body")",
                                folds: section == 1 ? presentation.folds : [],
                                showsLineNumbers: section == 1,
                                collapsed: Binding(
                                    get: { foldedBody == presentation.copyText ? collapsedRegions : [] },
                                    set: { foldedBody = presentation.copyText; collapsedRegions = $0 }
                                ),
                                onRendered: onRendered)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text(placeholder).font(.callout).foregroundStyle(.secondary).padding(12)
                Spacer()
            }
        }
        .frame(minWidth: 160, maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: WorkspaceStyle.panel))
        .onChange(of: message) { previous, next in
            copied = false
            if previous?.body != next?.body {
                foldedBody = nil
                collapsedRegions = []
            }
        }
        .onChange(of: section) { _, _ in copied = false }
    }

    private var copyLabel: String {
        if message?.truncated == true { return "Copy Preview" }
        return presentation?.isJSON == true ? "Copy JSON" : "Copy Body"
    }
}
