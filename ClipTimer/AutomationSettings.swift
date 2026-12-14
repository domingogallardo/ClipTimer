import SwiftUI

struct AutomationSettings: View {
    @ObservedObject var server: AutomationServer
    @State private var portText = ""

    private var validPort: UInt16? {
        guard let port = UInt16(portText), port > 0 else { return nil }
        return port
    }

    var body: some View {
        Form {
            Section("HTTP server") {
                Toggle("Enable local HTTP API", isOn: Binding(
                    get: { server.isEnabled },
                    set: { server.setEnabled($0) }
                ))
                HStack {
                    TextField("Port", text: $portText)
                        .onSubmit(applyPort)
                    Button("Apply", action: applyPort)
                        .disabled(validPort == nil || validPort == server.port)
                }
                if validPort == nil {
                    Text("Enter a port from 1 to 65535.")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Server status") {
                    switch server.status {
                    case .disabled:
                        Text("Disabled")
                    case .starting:
                        Text("Starting…")
                    case .listening:
                        Text("Listening")
                    case .failed(let reason):
                        Text(reason).foregroundStyle(.red)
                        Button("Retry") { server.start() }
                    }
                }
                if case .listening(let url) = server.status {
                    LabeledContent("URL") {
                        Text(url.absoluteString)
                            .textSelection(.enabled)
                    }
                }
            }

            Section("Bearer token") {
                HStack {
                    Button("Copy token") { server.copyToken() }
                    Button("Regenerate token") { server.regenerateToken() }
                }
                .disabled(server.isManagingToken)
                if let message = server.tokenMessage {
                    Text(message).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear { portText = String(server.port) }
    }

    private func applyPort() {
        if let validPort { server.setPort(validPort) }
    }
}
