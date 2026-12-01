import SwiftUI

struct CaptureControl: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        Button(action: model.toggle) {
            HStack(spacing: 8) {
                ZStack {
                    if model.busy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: model.running ? "stop.fill" : "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
                Text(model.busy ? "Please wait…" : (model.running ? "Stop" : "Start Capture"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(width: 148, height: 32)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(CaptureControlStyle(running: model.running))
        .disabled(model.busy)
        .help(model.busy ? "Please wait for the current operation to finish" :
              (model.running ? "Stop capture" : "Start capture"))
        .accessibilityLabel(model.running ? "Stop capture" : "Start capture")
        .accessibilityValue(model.busy ? "Please wait" : (model.running ? "Capturing" : "Stopped"))
    }
}

private struct CaptureControlStyle: ButtonStyle {
    let running: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let foreground = Color(nsColor: running ? WorkspaceStyle.error : WorkspaceStyle.onAccent)
        let boundary = Color(nsColor: running ? WorkspaceStyle.error : WorkspaceStyle.accent)
        let shape = RoundedRectangle(cornerRadius: 8)
        configuration.label
            .foregroundStyle(foreground)
            .background(Color(nsColor: running ? WorkspaceStyle.panel : WorkspaceStyle.accent), in: shape)
            .overlay {
                shape.fill(foreground.opacity(isEnabled ? (configuration.isPressed ? 0.14 : (hovering ? 0.08 : 0)) : 0))
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(boundary, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : 0.55)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering && isEnabled)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct MacCaptureToggle: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        Toggle("Capture Mac Traffic", isOn: Binding(
            get: { model.setMacProxy },
            set: { enabled in Task { await model.setMacCaptureEnabled(enabled) } }
        ))
        .toggleStyle(.checkbox)
        .disabled(model.busy || model.ruleOperation || model.recoveryNeeded)
        .help("Capture HTTP/HTTPS from apps using the selected Mac network service (\(model.service)). Changes require administrator approval. HTTPS requires trusting the Reqnivo CA. When stopped, applies on the next capture start.")
    }
}
