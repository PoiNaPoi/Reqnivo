import AppKit
import SwiftUI

struct SetupView: View {
    @ObservedObject var model: CaptureModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var showHTTPSDecryption = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Capture Settings").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox("Get started") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("1. Connect your client").font(.headline)
                            Text("For this Mac, enable Capture Mac Traffic. For a phone or emulator, allow local network access below and configure its proxy to this Mac’s LAN IP and port \(model.proxyPort).")
                            Text("2. Install and trust the certificate").font(.headline)
                            Button("Install Certificate on Mac / Device…") { dismiss(); openWindow(id: "install-certificate") }
                            Text("3. Choose HTTPS domains").font(.headline)
                            Text("Only selected domains are decrypted. Other HTTPS connections remain encrypted.")
                            Button("Choose Domains…") { showHTTPSDecryption = true }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                    Form {
                        TextField("Proxy port", value: $model.proxyPort, format: .number.grouping(.never))
                        TextField("Control port (localhost only)", value: $model.apiPort, format: .number.grouping(.never))
                        Toggle("Allow test devices on local network", isOn: $model.allowLAN)
                        Picker("Mac network service", selection: $model.service) {
                            ForEach(model.services, id: \.self) { Text($0).tag($0) }
                        }.disabled(!model.setMacProxy)
                    }.disabled(model.running || model.busy)
                    if model.allowLAN {
                        Text("Approve and manage devices using LAN Devices in the main window.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    MacCaptureToggle(model: model)
                    Group {
                        Text("Upstream HTTPS").font(.headline)
                        Toggle("Skip server certificate verification (debug only)", isOn: $model.skipUpstreamVerification)
                            .disabled(model.running || model.busy)
                        if model.skipUpstreamVerification {
                            Text("Server certificate and hostname checks will be skipped for all HTTPS hosts in this capture. A custom CA is not required. Enabled by default on each app launch. Changes apply on the next capture start.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        Text("Organization CA").font(.subheadline)
                        Text(model.hasUpstreamCA ? "Custom CA bundle installed" : "Using standard trusted CAs")
                            .font(.callout)
                        HStack {
                            Button(model.hasUpstreamCA ? "Replace CA File…" : "Choose CA File…", action: model.chooseUpstreamCA)
                            if model.hasUpstreamCA { Button("Remove Custom CA", action: model.removeUpstreamCA) }
                        }.disabled(model.running || model.busy || model.skipUpstreamVerification)
                        Text("Select a PEM CA bundle provided by your organization. It is added to the standard CAs for server verification. Certificate and hostname checks stay enabled when the skip option is off. Stop capture before changing it; changes apply on the next start.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Mac proxy changes require administrator approval. Stop restores the previous settings. A saved recovery record is checked on the next launch after an unexpected exit.")
                        .font(.caption).foregroundStyle(.secondary)
                    if model.recoveryNeeded {
                        Button("Restore Mac Proxy", action: model.restoreProxy).disabled(model.busy)
                    }
                    Divider()
                    Text("Device trust notes").font(.headline)
                    Text("Start capture once to create this Mac’s CA. On iOS, enable full trust in Certificate Trust Settings. Android/debug apps must trust the CA separately; disable pinning only in the debug build.")
                        .font(.callout).textSelection(.enabled)
                    HStack {
                        Button("Show Public CA Certificate", action: model.openCertificate)
                        Button("Open Setup Guide") {
                            if let url = URL(string: "https://docs.mitmproxy.org/stable/concepts/certificates/") { NSWorkspace.shared.open(url) }
                        }
                    }
                    Text("CA private keys stay on this Mac. Body previews are temporary (128 MiB disk budget), capped at 256 KiB; bodies over 1 MiB are streamed. Compressed/binary previews are omitted in this baseline.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 600, height: 650)
        .sheet(isPresented: $showHTTPSDecryption) { HTTPSDecryptionView(model: model) }
    }
}
