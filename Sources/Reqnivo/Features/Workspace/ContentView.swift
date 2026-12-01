import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: CaptureModel
    @ObservedObject var updateController: UpdateController

    var body: some View {
        Group {
            if updateController.isBlocked {
                UpdateBlockingView(updateController: updateController, captureModel: model)
            } else {
                VStack(spacing: 0) {
                    UpdateNotificationBanner(updateController: updateController)
                    CaptureWorkspace(model: model)
                }
            }
        }
        .frame(minWidth: 1050, minHeight: 700)
        .task {
            await updateController.checkOnLaunch(captureModel: model)
        }
        .alert("Reqnivo", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
}

struct CaptureWorkspace: View {
    @ObservedObject var model: CaptureModel
    var autosavePrefix = "Reqnivo"
    @Environment(\.openWindow) private var openWindow
    @State private var inspectorVisible = true
    @State private var columnResetRevision = 0
    @State private var showLANDevices = false
    @State private var searchFocusRequest = 0

    private var orderedHosts: [String] {
        model.hosts.filter { model.pinnedHosts.contains($0) } + model.hosts.filter { !model.pinnedHosts.contains($0) }
    }

    @ViewBuilder private func domainPinMenu(_ host: String) -> some View {
        Button(model.isHTTPSDecryptionEnabled(host) ? "Disable HTTPS Decryption" : "Enable HTTPS Decryption") {
            Task { await model.setHTTPSDecryption(host, enabled: !model.isHTTPSDecryptionEnabled(host)) }
        }.disabled(model.busy)
        Button(model.pinnedHosts.contains(host) ? "Unpin" : "Pin",
               systemImage: model.pinnedHosts.contains(host) ? "pin.slash" : "pin") {
            if model.pinnedHosts.contains(host) { model.pinnedHosts.remove(host) }
            else { model.pinnedHosts.insert(host) }
        }
    }

    private var scopeTitle: (title: String, icon: String) {
        switch model.sidebarSelection {
        case .all:
            return ("All Traffic", "network")
        case .domain(let host):
            return (host, "globe")
        case .domainPath(let host, let pathPrefix):
            return ("\(host) › \(pathPrefix)", "arrow.triangle.branch")
        case .client(let client):
            return ("Client: \(client)", "desktopcomputer")
        }
    }

    @ToolbarContentBuilder private var workspaceToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            CaptureToolbarButton(model: model)
                .keyboardShortcut("r", modifiers: [.command])
            StackedToolbarButton(title: "Clear", systemImage: "trash") { model.clearDisplay() }
                .help("Clear Display")
                .accessibilityLabel("Clear display")
            Divider().frame(height: 28)
            StackedToolbarButton(title: "Map Local", systemImage: "arrow.triangle.branch") { model.showMapLocalRules = true }
                .help("Manage Map Local rules")
                .accessibilityLabel("Map Local")
            StackedToolbarButton(title: model.paused.isEmpty ? "Breakpoints" : "Breakpoints (\(model.paused.count))",
                                 systemImage: "pause.circle") { model.showBreakpoints = true }
                .monospacedDigit()
                .help("Manage breakpoint rules")
                .accessibilityLabel(model.paused.isEmpty ? "Breakpoints" : "Breakpoints, \(model.paused.count) paused")
            StackedToolbarButton(title: "HTTPS", systemImage: "lock.open") { model.showHTTPSDecryption = true }
                .help("Choose domains to decrypt")
                .accessibilityLabel("HTTPS decryption")
            StackedToolbarButton(title: "Settings", systemImage: "slider.horizontal.3") { model.showSetup = true }
                .help("Capture settings")
                .accessibilityLabel("Capture settings")
            StackedToolbarButton(title: "Certificate", systemImage: "checkmark.seal") { openWindow(id: "install-certificate") }
                .help("Install certificate")
                .accessibilityLabel("Install certificate")
            Menu {
                Toggle("Inspector on Right", isOn: $model.inspectorOnRight)
                Toggle("Stack Request and Response", isOn: $model.messagesStacked)
                Button("Reset Traffic Columns") { columnResetRevision += 1 }
                Button("Focus Traffic Filter") { searchFocusRequest += 1 }.keyboardShortcut("f")
            } label: {
                Label("Layout", systemImage: "rectangle.split.2x2")
            }
            .menuStyle(.button)
            .buttonStyle(StackedToolbarButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Workspace Layout")
            .accessibilityLabel("Workspace layout")
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: $model.sidebarSelection) {
                    Section("Capture") {
                        HStack {
                            Label("All Traffic", systemImage: "network")
                            Spacer()
                            Text(model.retainedCount.formatted()).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .tag(SidebarFilter.all)
                        .accessibilityLabel("All Traffic, \(model.retainedCount) requests")
                    }
                    if !model.hosts.isEmpty {
                        Section("Domains") {
                            ForEach(orderedHosts, id: \.self) { host in
                                let paths = model.hostPaths[host] ?? []
                                if paths.isEmpty {
                                    HStack {
                                        Label(host, systemImage: "globe").lineLimit(1)
                                        if model.pinnedHosts.contains(host) { Image(systemName: "pin.fill").foregroundStyle(.secondary) }
                                        Spacer()
                                        Text((model.hostCounts[host] ?? 0).formatted())
                                            .foregroundStyle(.secondary).monospacedDigit()
                                    }
                                    .tag(SidebarFilter.domain(host))
                                    .help(host)
                                    .contextMenu { domainPinMenu(host) }
                                    .accessibilityLabel("Domain \(host), \(model.hostCounts[host] ?? 0) requests")
                                } else {
                                    DisclosureGroup {
                                        ForEach(paths) { item in
                                            HStack {
                                                Label(item.pathPrefix, systemImage: "arrow.turn.down.right").lineLimit(1)
                                                Spacer()
                                                Text(item.count.formatted())
                                                    .foregroundStyle(.secondary).monospacedDigit()
                                            }
                                            .tag(SidebarFilter.domainPath(host: host, pathPrefix: item.pathPrefix))
                                            .help("\(host)\(item.pathPrefix)")
                                            .accessibilityLabel("Path \(item.pathPrefix) on \(host), \(item.count) requests")
                                        }
                                    } label: {
                                        HStack {
                                            Label(host, systemImage: "globe").lineLimit(1)
                                            if model.pinnedHosts.contains(host) { Image(systemName: "pin.fill").foregroundStyle(.secondary) }
                                            Spacer()
                                            Text((model.hostCounts[host] ?? 0).formatted())
                                                .foregroundStyle(.secondary).monospacedDigit()
                                        }
                                        .tag(SidebarFilter.domain(host))
                                        .help(host)
                                        .contextMenu { domainPinMenu(host) }
                                        .accessibilityLabel("Domain \(host), \(model.hostCounts[host] ?? 0) requests")
                                    }
                                }
                            }
                        }
                    }
                    if !model.clients.isEmpty {
                        Section("Clients") {
                            ForEach(model.clients, id: \.self) { client in
                                HStack {
                                    Label(client, systemImage: client == "127.0.0.1" || client == "localhost" ? "desktopcomputer" : "laptopcomputer.and.ipad").lineLimit(1)
                                    Spacer()
                                    Text((model.clientCounts[client] ?? 0).formatted())
                                        .foregroundStyle(.secondary).monospacedDigit()
                                }
                                .tag(SidebarFilter.client(client))
                                .help("Traffic from \(client)")
                                .accessibilityLabel("Client \(client), \(model.clientCounts[client] ?? 0) requests")
                            }
                        }
                    }
                }
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .background(Color(nsColor: WorkspaceStyle.sidebar))
                Divider()
                CaptureStatusView(model: model, onLANDevices: { showLANDevices = true },
                                  onCertificate: { openWindow(id: "install-certificate") })
            }
            .background(Color(nsColor: WorkspaceStyle.sidebar))
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Label(scopeTitle.title, systemImage: scopeTitle.icon)
                        .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .help(scopeTitle.title)
                        .layoutPriority(-1)
                    Spacer()
                    Text("\(model.rows.count.formatted()) of \(model.retainedCount.formatted()) retained")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Button { inspectorVisible.toggle() } label: {
                        Label(inspectorVisible && model.selectedID != nil ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
                    }
                    .labelStyle(.iconOnly)
                    .disabled(model.selectedID == nil)
                    .help(model.selectedID == nil ? "Select a request to inspect its details" :
                          (inspectorVisible ? "Hide Inspector" : "Show Inspector"))
                }.padding(.horizontal, 12).padding(.vertical, 8)
                TrafficFilterControls(model: model, focusRequest: searchFocusRequest)
                Divider()
                WorkspaceSplit(vertical: model.inspectorOnRight, autosaveName: autosavePrefix + ".Workspace",
                               firstMinimum: model.inspectorOnRight ? 320 : 180,
                               secondMinimum: model.inspectorOnRight ? 380 : 260,
                               secondCollapsed: model.selectedID == nil || !inspectorVisible) {
                    TrafficTable(rows: model.rows, selectedID: $model.selectedID,
                                 pinnedIDs: model.pinnedIDs,
                                 filterRevision: model.filterRevision, columnResetRevision: columnResetRevision,
                                 onSelection: model.selectTraffic, onSortChanged: model.updateTrafficSort,
                                 onPin: model.setPinned,
                                 onFilter: { _ = model.addFilter(field: $0, value: $1, excluded: $2) },
                                 canEditFilters: model.queryError == nil, onMapLocal: model.openMapLocal,
                                 onBreakpoint: model.openBreakpointRules,
                                 onReloaded: model.markTableReloaded, autosaveName: autosavePrefix + ".TrafficTable")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay {
                            if model.rows.isEmpty {
                                ContentUnavailableView {
                                    Label(model.retainedCount > 0 ? "No matching traffic" : (model.running ? "Waiting for requests" : "Your traffic, in view"),
                                          systemImage: "network")
                                } description: {
                                    Text(model.retainedCount > 0 ? "Change the filter or select All Traffic." :
                                         (model.running ? "Route a browser or test device through port \(model.proxyPort)." :
                                          "Start capture, then enable Capture Mac Traffic or configure a client."))
                                } actions: {
                                    if model.retainedCount > 0 {
                                        if !model.search.isEmpty { Button("Clear Search") { model.search = "" } }
                                        if model.sidebarSelection != .all { Button("All Traffic") { model.sidebarSelection = .all } }
                                    } else if model.running {
                                        Button("Set Up Capture…") { model.showSetup = true }
                                    } else {
                                        CaptureControl(model: model)
                                    }
                                }
                            }
                        }
                } second: {
                    VStack(spacing: 0) {
                        if let flow = model.detail?.flow.summary, flow.tlsPassthrough == true {
                            EncryptedTrafficView(host: flow.host,
                                                 decryptionEnabled: model.isHTTPSDecryptionEnabled(flow.host),
                                                 busy: model.busy,
                                                 onEnable: { Task { await model.setHTTPSDecryption(flow.host, enabled: true) } },
                                                 onSettings: { model.showHTTPSDecryption = true })
                        } else {
                            InspectorView(detail: model.detail, loading: model.loadingDetail, messagesStacked: model.messagesStacked,
                                          onRendered: { model.markSelectionRendered(flowID: $0) },
                                          autosaveName: autosavePrefix + ".Messages",
                                          onSideBySide: { model.messagesStacked = false })
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                HStack(spacing: 12) {
                    Circle().fill(Color(nsColor: model.running ? WorkspaceStyle.success : WorkspaceStyle.textSecondary))
                        .frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(model.status).lineLimit(1).help(model.status).layoutPriority(1)
                    Spacer()
                    Text("\(model.total.formatted()) captured")
                    Button { model.showMetrics = true } label: {
                        Text("RAM \(model.memory) · CPU \(model.cpu)").monospacedDigit()
                    }.buttonStyle(.plain).help("UI + engine process tree; CPU is a decaying average sampled by ps")
                    Text((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                         .map { "v\($0)" } ?? "Development build")
                }.font(.system(size: 11)).foregroundStyle(Color(nsColor: WorkspaceStyle.textSecondary))
                    .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .background(Color(nsColor: WorkspaceStyle.workspace))
        }
        .navigationTitle("Reqnivo")
        .toolbar { workspaceToolbar }
        .sheet(isPresented: $model.showSetup) { SetupView(model: model) }
        .sheet(isPresented: $showLANDevices) { LANDevicesView(model: model) }
        .sheet(isPresented: $model.showHTTPSDecryption) { HTTPSDecryptionView(model: model) }
        .onChange(of: model.showCertificateInstaller) { _, show in
            if show { openWindow(id: "install-certificate"); model.showCertificateInstaller = false }
        }
        .onChange(of: model.showMapLocalRules) { _, show in
            if show { openWindow(id: "map-local"); model.showMapLocalRules = false }
        }
        .onChange(of: model.showBreakpoints) { _, show in
            if show { openWindow(id: "breakpoint-rules"); model.showBreakpoints = false }
        }
        .onChange(of: model.showPausedTraffic) { _, show in
            if show { openWindow(id: "paused-traffic"); model.showPausedTraffic = false }
        }
        .sheet(isPresented: $model.showMetrics) { MetricsView(model: model) }
    }
}

private struct CaptureStatusView: View {
    @ObservedObject var model: CaptureModel
    let onLANDevices: () -> Void
    let onCertificate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(model.captureStatusText, systemImage: model.running ? "record.circle" : "stop.circle")
                .fontWeight(.medium)
                .foregroundStyle(Color(nsColor: WorkspaceStyle.textPrimary))
                .accessibilityLabel("Capture engine: \(model.captureStatusText)")
            MacCaptureToggle(model: model)
            Label(model.macProxyStatusText, systemImage: "desktopcomputer")
                .foregroundStyle(Color(nsColor: model.recoveryNeeded ? WorkspaceStyle.error : WorkspaceStyle.textSecondary))
                .accessibilityLabel("Mac system proxy: \(model.macProxyStatusText)")
            if model.recoveryNeeded {
                Button("Restore Mac Proxy", action: model.restoreProxy).disabled(model.busy)
            }
            Label(model.lanStatusText, systemImage: "wifi")
                .accessibilityLabel("Network access: \(model.lanStatusText)")
            if model.allowLAN {
                Button("LAN Devices (\(model.lanDevices.filter { !$0.approved }.count) waiting)", action: onLANDevices)
                    .accessibilityLabel("LAN Devices, \(model.lanDevices.filter { !$0.approved }.count) waiting for approval")
            }
            Divider()
            Label(model.caTrustStatus == .notGenerated && model.running ? "Waiting for capture CA" : model.caStatusText,
                  systemImage: model.caTrustStatus == .trusted ? "lock.shield" : "exclamationmark.shield")
                .accessibilityLabel("CA certificate: \(model.caStatusText)")
            if model.caTrustStatus == .notTrusted {
                Button("Install Certificate…", systemImage: "checkmark.seal", action: onCertificate)
                    .accessibilityLabel("Install certificate")
            } else if model.caTrustStatus == .notGenerated && !model.running {
                CaptureControl(model: model)
            }
            Button("Set Up Capture & HTTPS…") { model.showSetup = true }
                .buttonStyle(.link)
                .help("Trust is checked on this Mac only. Phones, emulators, and apps with their own trust stores require separate CA setup.")
        }
        .font(.system(size: 11))
        .foregroundStyle(Color(nsColor: WorkspaceStyle.textSecondary))
        .fixedSize(horizontal: false, vertical: true)
        .tint(Color(nsColor: WorkspaceStyle.accent))
        .padding(12)
        // Minimum-size probes must not wrap status text at a near-zero width.
        .frame(minWidth: 200, alignment: .leading)
    }
}
