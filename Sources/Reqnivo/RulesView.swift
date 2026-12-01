import SwiftUI
import AppKit

struct RulesView: View {
    @ObservedObject var model: CaptureModel
    let kind: DebugRuleKind
    @Environment(\.dismiss) private var dismiss
    @StateObject private var workspace: RuleWorkspace
    @Environment(\.openWindow) private var openWindow
    private let browserKey: String
    private let hasSavedDisclosure: Bool
    @State private var browseMode: RuleBrowseMode
    @State private var collapsedGroups: Set<String>
    @State private var searchCollapsedGroups: Set<String> = []
    private var draft: RuleWorkspaceDraft {
        get { workspace.draft }
        nonmutating set { workspace.draft = newValue }
    }
    private var localError: String? {
        get { workspace.error }
        nonmutating set { workspace.error = newValue }
    }

    init(model: CaptureModel, kind: DebugRuleKind) {
        self.model = model
        self.kind = kind
        _workspace = StateObject(wrappedValue: RuleWorkspace(model: model, kind: kind))
        let key = "Reqnivo.Rules.\(kind.rawValue).\(model.ruleStore.root.path)"
        browserKey = key
        let saved = UserDefaults.standard.stringArray(forKey: key + ".collapsed")
        hasSavedDisclosure = saved != nil
        _browseMode = State(initialValue: UserDefaults.standard.string(forKey: key + ".mode")
            .flatMap(RuleBrowseMode.init(rawValue:)) ?? .path)
        let nestedGroups = RulePathTree.nodes(for: model.rules.filter { $0.kind == kind.rawValue })
            .flatMap { $0.children.flatMap(\.groupIDs) }
        _collapsedGroups = State(initialValue: saved.map { Set($0) } ?? Set(nestedGroups))
    }
    @State private var search = ""
    @State private var stateFilter = RuleStateFilter.all
    @State private var selectedRuleIDs: Set<String> = []
    @State private var loaded = false
    @State private var prefillNotice: (ruleID: String, message: String)?
    @FocusState private var searchFocused: Bool

    private var visibleRules: [DebugRule] { draft.filtered(search, state: stateFilter) }
    private var pathNodes: [RulePathNode] { RulePathTree.nodes(for: visibleRules) }
    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isFiltering: Bool {
        isSearching || stateFilter != .all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("\(kind.title) Rules", systemImage: kind.symbol).font(.title2.bold())
                    Text("\(draft.rules.filter(\.enabled).count) enabled / \(draft.rules.count)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if kind == .mapLocal {
                        Button("Import…", action: importRules)
                        Menu("Export…") {
                            Button("Export Selected (\(selectedRuleIDs.count))…") { exportRules(selectedIDs: selectedRuleIDs) }
                                .disabled(selectedRuleIDs.isEmpty)
                            Button("Export All…") { exportRules() }
                                .disabled(draft.rules.isEmpty)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if kind == .breakpoint {
                        Button("Paused Traffic (\(model.paused.count))") { openWindow(id: "paused-traffic") }
                    }
                }
                Text(kind == .mapLocal
                     ? "The first enabled matching rule wins. Select a rule to edit its response."
                     : "Pause matching requests or responses to inspect, edit, continue or cancel them.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }.padding(16)
            Divider()
            HSplitView {
                sidebar.frame(minWidth: 260, idealWidth: 310, maxWidth: 420)
                editor.frame(minWidth: 580, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    if let localError {
                        Label(localError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red).textSelection(.enabled)
                    } else {
                        Text(workspace.notice).foregroundStyle(.secondary)
                    }
                    Text(kind == .mapLocal ? "Only Map Local rules are changed. Breakpoint rules are preserved."
                         : "Only breakpoint rules are changed. Already paused traffic remains paused.")
                        .foregroundStyle(.secondary)
                }.font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
        }.frame(minWidth: 960, minHeight: 680)
            .onAppear {
                if !loaded {
                    loaded = true
                    workspace.load()
                    if let id = draft.selectedID { selectedRuleIDs = [id] }
                    if !hasSavedDisclosure { revealSelection() }
                }
                consumePrefill()
                loadSelectedBody()
            }
            .onChange(of: model.pendingMapLocal?.rule.id) { _, _ in consumePrefill() }
            .onChange(of: model.pendingBreakpoint?.id) { _, _ in consumePrefill() }
            .onChange(of: draft.selectedID) { _, id in
                if let id, !selectedRuleIDs.contains(id) { selectedRuleIDs = [id] }
                loadSelectedBody()
            }
            .onChange(of: visibleRules.map(\.id)) { _, _ in reconcileSelection() }
            .onChange(of: search) { _, _ in searchCollapsedGroups = [] }
            .onChange(of: browseMode) { _, mode in
                UserDefaults.standard.set(mode.rawValue, forKey: browserKey + ".mode")
                if mode == .path { revealSelection() }
            }
            .onChange(of: collapsedGroups) { _, groups in
                UserDefaults.standard.set(groups.sorted(), forKey: browserKey + ".collapsed")
            }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Name, host, path, method, status", text: $search)
                        .textFieldStyle(.plain).accessibilityLabel("Search rules")
                        .focused($searchFocused)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                HStack(spacing: 8) {
                    Picker("Filter rules", selection: $stateFilter) {
                        ForEach(RuleStateFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    if isFiltering {
                        Button(action: resetFilters) { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(.plain).accessibilityLabel("Reset filters")
                            .help("Reset search and filters")
                    }
                }
                HStack {
                    Picker("Browse rules", selection: $browseMode) {
                        ForEach(RuleBrowseMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 142)
                    .help("Path groups rules by host and route without changing priority. Switch to Priority to reorder.")
                    Spacer()
                    Text(isFiltering ? "\(visibleRules.count) / \(draft.rules.count)" : "\(draft.rules.count) rules")
                        .lineLimit(1).monospacedDigit()
                        .help("\(visibleRules.count) of \(draft.rules.count) rules")
                }.font(.caption).foregroundStyle(.secondary)
            }.padding(12)
            Divider()
            Group {
                if kind == .mapLocal {
                    List(selection: Binding(get: { selectedRuleIDs }, set: { ids in
                        selectRules(ids)
                    })) { ruleRows }
                } else {
                    List(selection: Binding(get: { draft.selectedID }, set: { id in
                        selectRules(Set(id.map { [$0] } ?? []))
                    })) { ruleRows }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if visibleRules.isEmpty {
                    ContentUnavailableView(isFiltering ? "No matching rules" : "No rules yet",
                                           systemImage: isFiltering ? "magnifyingglass" : kind.symbol,
                                           description: Text(isFiltering ? "Try another search or reset the filters." : "Click Add to create your first rule."))
                        .allowsHitTesting(false)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button { add() } label: { Label("Add", systemImage: "plus") }
                    Button {
                        draft.duplicateSelected()
                        resetFilters()
                        revealSelection()
                    } label: { Label("Duplicate", systemImage: "doc.on.doc") }
                        .disabled(draft.selectedID == nil)
                    Spacer(minLength: 0)
                }
                HStack {
                    Button { move(-1) } label: { Image(systemName: "arrow.up") }
                        .accessibilityLabel("Move rule up")
                        .help("Switch to Priority and reset filters to move this rule up.").disabled(!canMove(-1))
                    Button { move(1) } label: { Image(systemName: "arrow.down") }
                        .accessibilityLabel("Move rule down")
                        .help("Switch to Priority and reset filters to move this rule down.").disabled(!canMove(1))
                    Spacer()
                    Button("Delete", role: .destructive) {
                        if kind == .mapLocal {
                            draft.removeRules(withIDs: selectedRuleIDs)
                            selectedRuleIDs = Set(draft.selectedID.map { [$0] } ?? [])
                        } else {
                            draft.removeSelected()
                        }
                    }.disabled(kind == .mapLocal ? selectedRuleIDs.isEmpty : draft.selectedID == nil)
                }
                if kind == .mapLocal {
                    Text("\(selectedRuleIDs.count) selected · ⌘/Shift-click for multiple")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(12)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .background {
            Button("Find Rule") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command).hidden()
        }
    }

    @ViewBuilder private var ruleRows: some View {
        if browseMode == .path {
            RulePathRows(nodes: pathNodes, expansion: expansionBinding, ruleRow: pathRuleRow)
        } else {
            ForEach(visibleRules) { rule in ruleRow(rule) }
        }
    }

    @ViewBuilder private func pathRuleRow(_ id: String, _ endpoint: String) -> some View {
        if let rule = draft.rules.first(where: { $0.id == id }) {
            ruleRow(rule, endpoint: endpoint)
        }
    }

    private func ruleRow(_ rule: DebugRule, endpoint: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("Enable \(rule.name)", isOn: enabledBinding(for: rule.id))
                .labelsHidden().toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    if let endpoint {
                        Text(rule.method).font(.caption.monospaced().bold()).fixedSize()
                        Text(endpoint).font(.headline.monospaced()).lineLimit(1)
                    } else {
                        Text(rule.name).font(.headline).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if kind == .mapLocal {
                        Text("HTTP \(rule.status)").font(.caption.monospacedDigit().bold())
                            .fixedSize()
                    } else {
                        Text([rule.request ? "REQ" : nil, rule.response ? "RES" : nil].compactMap { $0 }.joined(separator: " + "))
                            .font(.caption.bold()).fixedSize()
                    }
                }
                Text(endpoint == nil ? "\(rule.method) \(rule.urlPattern ?? (rule.host + rule.path))" : rule.name)
                    .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                if let index = draft.rules.firstIndex(where: { $0.id == rule.id }) {
                    Text("#\(index + 1) · \(rule.enabled ? "Enabled" : "Disabled")")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 6).tag(rule.id)
            .help("\(rule.name)\n\(rule.method) \(rule.urlPattern ?? (rule.host + rule.path))")
    }

    private func expansionBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { !(isSearching ? searchCollapsedGroups : collapsedGroups).contains(id) },
                set: { expanded in
                    if isSearching {
                        if expanded { searchCollapsedGroups.remove(id) } else { searchCollapsedGroups.insert(id) }
                    } else {
                        if expanded { collapsedGroups.remove(id) } else { collapsedGroups.insert(id) }
                    }
                })
    }

    private func revealSelection() {
        guard browseMode == .path else { return }
        let ids = draft.selectedID.map { Set([$0]) } ?? selectedRuleIDs
        let ancestors = Set(ids.flatMap { id in
            pathNodes.compactMap { $0.ancestors(of: id) }.flatMap { $0 }
        })
        if isSearching { searchCollapsedGroups.subtract(ancestors) }
        else { collapsedGroups.subtract(ancestors) }
    }

    private func selectRules(_ ids: Set<String>) {
        // AppKit selection callbacks can run inside a SwiftUI update or while folders disappear.
        Task { @MainActor in
            let visible = Set(visibleRules.map(\.id))
            guard ids.isSubset(of: visible) else { return }
            if ids.isEmpty, !selectedRuleIDs.isDisjoint(with: visible) { return }
            selectedRuleIDs = ids
            draft.selectedID = ids.count == 1 ? ids.first : nil
        }
    }

    private func resetFilters() {
        search = ""
        stateFilter = .all
    }

    private func reconcileSelection() {
        let visibleIDs = Set(visibleRules.map(\.id))
        selectedRuleIDs.formIntersection(visibleIDs)
        if let id = draft.selectedID, visibleIDs.contains(id) {
            selectedRuleIDs.insert(id)
        } else if kind == .mapLocal, !selectedRuleIDs.isEmpty {
            draft.selectedID = selectedRuleIDs.count == 1 ? selectedRuleIDs.first : nil
        } else {
            draft.selectedID = visibleRules.first?.id
            selectedRuleIDs = Set(draft.selectedID.map { [$0] } ?? [])
        }
    }

    @ViewBuilder private var editor: some View {
        if let index = draft.rules.firstIndex(where: { $0.id == draft.selectedID }) {
            let id = draft.rules[index].id
            RuleEditor(rule: $workspace.draft.rules[index], textBody: bodyBinding(for: id),
                       bodyNotice: prefillNotice?.ruleID == id ? prefillNotice?.message : nil,
                       fileName: draft.fileNames[id],
                       onSourceChange: { source in
                           do { try draft.setSource(source, for: id, store: model.ruleStore); localError = nil }
                           catch { localError = error.localizedDescription }
                       },
                       onChooseFile: { chooseFile(for: id) }, onReloadBody: loadSelectedBody)
                .id(id)
        } else if kind == .mapLocal, selectedRuleIDs.count > 1 {
            ContentUnavailableView("\(selectedRuleIDs.count) rules selected", systemImage: "checkmark.circle",
                                   description: Text("Choose Export Selected or Delete to act on these rules, or select one rule to edit."))
        } else if isFiltering, visibleRules.isEmpty {
            ContentUnavailableView {
                Label("No matching rules", systemImage: "magnifyingglass")
            } description: {
                Text("Try a name, host, path, method or HTTP status, or reset the filters.")
            } actions: {
                Button("Reset Filters", action: resetFilters)
            }
        } else {
            ContentUnavailableView("No \(kind.title) rule selected", systemImage: kind.symbol,
                                   description: Text("Select a rule or click Add to create one."))
        }
    }

    private func enabledBinding(for id: String) -> Binding<Bool> {
        Binding(get: { draft.rules.first(where: { $0.id == id })?.enabled ?? false },
                set: { value in
                    if let index = draft.rules.firstIndex(where: { $0.id == id }) { draft.rules[index].enabled = value }
                })
    }

    private func bodyBinding(for id: String) -> Binding<String>? {
        guard draft.textBodies[id] != nil else { return nil }
        return Binding(get: { draft.textBodies[id] ?? "" }, set: { draft.setBody($0, for: id) })
    }

    private func loadSelectedBody() {
        guard let id = draft.selectedID else { return }
        do { try workspace.loadBody(for: id); localError = nil }
        catch { localError = error.localizedDescription }
    }

    private func chooseFile(for id: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try draft.chooseFile(url, for: id, store: model.ruleStore); localError = nil }
        catch { localError = error.localizedDescription }
    }

    private func importRules() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Import Reqnivo JSON or Map Local .config. Rules are appended."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 256 * 1024 * 1024 else { throw AppFailure("Import file exceeds 256 MiB") }
            let entries = try MapLocalTransfer.decode(Data(contentsOf: url))
            draft = try MapLocalTransfer.append(entries, to: draft, store: model.ruleStore,
                                                otherRuleCount: model.rules.filter { $0.kind != "mapLocal" }.count)
            resetFilters()
            revealSelection()
            localError = nil
        } catch { localError = error.localizedDescription }
    }

    private func exportRules(selectedIDs: Set<String>? = nil) {
        do {
            let data = try MapLocalTransfer.export(draft, store: model.ruleStore, selectedIDs: selectedIDs)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Map Local.json"
            panel.message = selectedIDs == nil
                ? "Export all Map Local rules with their response bodies."
                : "Export \(selectedIDs?.count ?? 0) selected Map Local rules with their response bodies."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            localError = nil
        } catch { localError = error.localizedDescription }
    }

    private func consumePrefill() {
        if kind == .breakpoint, let pending = model.pendingBreakpoint {
            draft.add(pending)
            resetFilters()
            revealSelection()
            model.pendingBreakpoint = nil
            return
        }
        guard kind == .mapLocal, let prefill = model.pendingMapLocal else { return }
        var pending = prefill.rule
        pending.bodySource = .text
        draft.add(pending)
        resetFilters()
        revealSelection()
        if let body = prefill.body {
            draft.setBody(MessagePreview.prettyJSON(body, maximumBytes: RuleStore.maximumMockBytes) ?? body, for: pending.id)
        }
        if let notice = prefill.notice { prefillNotice = (pending.id, notice) }
        model.pendingMapLocal = nil
        loadSelectedBody()
    }

    private func add() {
        var rule = DebugRule()
        rule.kind = kind.rawValue
        rule.name = kind == .mapLocal ? "Local response" : "Pause traffic"
        if kind == .mapLocal { rule.bodySource = .text }
        if let flow = model.detail?.flow.summary {
            rule.host = URLComponents(string: flow.url)?.host ?? flow.host
            rule.path = flow.path
            rule.method = flow.method
        }
        draft.add(rule)
        resetFilters()
        revealSelection()
    }

    private func move(_ offset: Int) {
        guard canMove(offset), let index = draft.rules.firstIndex(where: { $0.id == draft.selectedID }) else { return }
        draft.rules.swapAt(index, index + offset)
    }

    private func canMove(_ offset: Int) -> Bool {
        guard browseMode == .priority, !isFiltering,
              let index = draft.rules.firstIndex(where: { $0.id == draft.selectedID }) else { return false }
        return draft.rules.indices.contains(index + offset)
    }
}

private struct RulePathRows<Row: View>: View {
    let nodes: [RulePathNode]
    let expansion: (String) -> Binding<Bool>
    let ruleRow: (String, String) -> Row

    var body: some View {
        ForEach(nodes) { node in
            if let id = node.ruleID {
                ruleRow(id, node.title).tag(id).selectionDisabled(false)
            } else {
                DisclosureGroup(isExpanded: expansion(node.id)) {
                    RulePathRows(nodes: node.children, expansion: expansion, ruleRow: ruleRow)
                } label: {
                    HStack {
                        Label(node.title, systemImage: node.isHost ? "globe" : "folder")
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(node.ruleCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .help("\(node.title) · \(node.ruleCount) rules")
                    .accessibilityLabel("\(node.title), \(node.ruleCount) rules")
                }.selectionDisabled()
            }
        }
    }
}

private struct RuleEditor: View {
    @Binding var rule: DebugRule
    let textBody: Binding<String>?
    let bodyNotice: String?
    let fileName: String?
    let onSourceChange: (MockBodySource) -> Void
    let onChooseFile: () -> Void
    let onReloadBody: () -> Void
    private enum Section: String, CaseIterable {
        case body = "Body"
        case headers = "Headers"
        case matching = "Matching"
    }

    @State private var section = Section.body
    @State private var editorCommand: SyntaxTextEditor.Command?
    @State private var formattingError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TextField("Rule name", text: $rule.name)
                        .font(.title3.bold()).textFieldStyle(.plain)
                        .accessibilityLabel("Rule name")
                    Toggle("Enabled", isOn: $rule.enabled).toggleStyle(.switch).controlSize(.small)
                        .fixedSize()
                }
                Text("\(rule.method) \(rule.urlPattern ?? (rule.host + rule.path))")
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(2).textSelection(.enabled)
                    .help(rule.urlPattern ?? (rule.host + rule.path))
                if rule.kind == "mapLocal" {
                    HStack(spacing: 20) {
                        HStack(spacing: 8) {
                            Text("HTTP status").font(.callout.bold())
                            TextField("HTTP status", value: $rule.status, format: .number.grouping(.never))
                                .frame(width: 72)
                                .accessibilityLabel("HTTP status")
                                .help("Response status from 200 to 599")
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {
                            Text("Delay (ms)").font(.caption).foregroundStyle(.secondary)
                            TextField("Delay", value: $rule.delayMilliseconds, format: .number.grouping(.never))
                                .frame(width: 72).accessibilityLabel("Response delay in milliseconds")
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    Picker("Rule section", selection: Binding(get: { section }, set: {
                        editorCommand = nil
                        formattingError = nil
                        section = $0
                    })) {
                        ForEach(Section.allCases, id: \.self) { item in
                            Text(item == .headers ? "Headers (\(headerCount))" : item.rawValue).tag(item)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                        .accessibilityIdentifier("rule-section")
                }
            }.padding(16)
            Divider()
            if rule.kind == "mapLocal" {
                switch section {
                case .body: bodyEditor
                case .headers: headersEditor
                case .matching: matchingEditor
                }
            } else {
                matchingEditor
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerCount: Int {
        rule.headers.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    private var matchingEditor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Matching") {
                    Form {
                        if rule.urlPattern != nil {
                            TextField("URL pattern", text: Binding(get: { rule.urlPattern ?? "" }, set: { rule.urlPattern = $0 }))
                            Toggle("Include subpaths", isOn: Binding(get: { rule.includeSubpaths ?? false }, set: { rule.includeSubpaths = $0 }))
                        } else {
                            TextField("Host", text: $rule.host)
                            TextField("Path + query", text: $rule.path)
                        }
                        Picker("Method", selection: $rule.method) {
                            ForEach(["*", "GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "HEAD"], id: \.self) { Text($0).tag($0) }
                        }
                    }.formStyle(.columns).textFieldStyle(.roundedBorder)
                        .fixedSize(horizontal: false, vertical: true).padding(8)
                }
                Text("Host and path include query matching. * matches any text; ? matches one character.")
                    .font(.caption).foregroundStyle(.secondary)
                if rule.kind == "mapLocal" {
                    Text("Matching streaming uploads are cancelled; request body must have a known size up to 1 MiB.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    GroupBox("Pause") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("Pause request before forwarding", isOn: $rule.request)
                            Toggle("Pause response before returning", isOn: $rule.response)
                            Text("Paused Traffic opens automatically to edit and continue. Stop cancels paused items. At most 32 items can wait; additional matches are cancelled.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var headersEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Response headers", systemImage: "list.bullet.rectangle").font(.headline)
            Text("One Name: value per line. Use Content-Type: application/json for JSON.")
                .font(.caption).foregroundStyle(.secondary)
            SyntaxTextEditor(text: $rule.headers, syntax: .headers, accessibilityName: "Mock response headers")
                .frame(maxWidth: .infinity, maxHeight: .infinity).border(.quaternary)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var bodyEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let bodyNotice {
                Label(bodyNotice, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Label("Response body", systemImage: "curlybraces").font(.headline)
                Spacer()
                Picker("Body source", selection: Binding(get: { rule.bodySource ?? .file }, set: {
                    editorCommand = nil
                    formattingError = nil
                    onSourceChange($0)
                })) {
                    Text("Text / JSON").tag(MockBodySource.text)
                    Text("File").tag(MockBodySource.file)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            if rule.bodySource == .text {
                if let textBody {
                    HStack {
                        Button("Format JSON") { editorCommand = .init(kind: .format) }
                        Spacer()
                        Button("Collapse All") { editorCommand = .init(kind: .collapseAll) }
                        Button("Expand All") { editorCommand = .init(kind: .expandAll) }
                    }
                    SyntaxTextEditor(text: textBody, syntax: .json, accessibilityName: "Mock response body",
                                     command: editorCommand, onError: { formattingError = $0 })
                        .frame(maxWidth: .infinity, maxHeight: .infinity).border(.quaternary)
                    if let formattingError {
                        Label(formattingError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red).textSelection(.enabled)
                    }
                    let count = textBody.wrappedValue.utf8.count
                    Text("\(count.formatted()) / \(RuleStore.maximumMockBytes.formatted()) UTF-8 bytes")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(count > RuleStore.maximumMockBytes ? Color.red : Color.secondary)
                    if textBody.wrappedValue.utf16.count > SyntaxTextEditor.maximumHighlightedCharacters {
                        Text("Syntax colors cover the first 256K UTF-16 characters. The entire body is saved.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    ContentUnavailableView {
                        Label("Body could not be loaded", systemImage: "doc.badge.ellipsis")
                    } description: {
                        Text("Your saved response file has not been changed.")
                    } actions: {
                        Button("Reload Body", action: onReloadBody)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView {
                    Label(fileName ?? (rule.file.isEmpty ? "No response file selected" : "Saved response file"), systemImage: "doc")
                } description: {
                    Text("Choose a local response file, or switch to Text / JSON to edit UTF-8 content.")
                } actions: {
                    Button("Choose Response File…", action: onChooseFile)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text("Text and files support up to 8 MiB.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
