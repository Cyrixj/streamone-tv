import SwiftUI

struct LoginView: View {
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: LoginViewModel
    let notice: String?

    @FocusState private var focusedField: Field?
    @State private var showingHTTPConfirmation = false

    private enum Field: Hashable {
        case server, username, password, remember, connect
    }

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                StreamNitLogo()
                Text("Connect your TV provider")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 18) {
                credentialField("Server URL", hint: "https://provider.example", text: $viewModel.serverAddress, field: .server, identifier: "serverURLField")
                credentialField("Username", hint: "Provider username", text: $viewModel.username, field: .username, identifier: "usernameField")
                VStack(alignment: .leading, spacing: 6) {
                    SecureField("Password", text: $viewModel.password, prompt: Text("Provider password"))
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .accessibilityIdentifier("passwordField")
                    if let message = viewModel.fieldErrors["password"] { fieldError(message) }
                }

                Toggle("Remember login securely on this Apple TV", isOn: $viewModel.rememberLogin)
                    .toggleStyle(StreamToggleStyle())
                    .focused($focusedField, equals: .remember)
                    .accessibilityIdentifier("rememberLoginToggle")

                if viewModel.requiresHTTPConfirmation {
                    Label("This server uses unencrypted HTTP. Your username and password can be seen by others on the network.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("httpSecurityWarning")
                }

                if let notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary)
                }
                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("loginError")
                }

                Button(action: connect) {
                    HStack {
                        if viewModel.isConnecting { ProgressView().padding(.trailing, 8) }
                        Text(viewModel.isConnecting ? "Connecting…" : "Connect")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(StreamFocusStyle())
                .disabled(viewModel.isConnecting)
                .focused($focusedField, equals: .connect)
                .accessibilityIdentifier("connectButton")
            }
            .frame(maxWidth: 760)
        }
        .padding(palette.isStreamNit ? 48 : 0)
        .background {
            if palette.isStreamNit { StreamNitPanel() }
        }
        .padding(70)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StreamBackdrop())
        .tint(palette.accent)
        .onAppear { focusedField = .server }
        .confirmationDialog("Use an unencrypted connection?", isPresented: $showingHTTPConfirmation, titleVisibility: .visible) {
            Button("Send Login over HTTP", role: .destructive) {
                Task { await viewModel.connect(confirmedInsecureHTTP: true) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("HTTP does not encrypt your provider login. Continue only if you trust this network and provider.")
        }
    }

    private func credentialField(_ title: String, hint: String, text: Binding<String>, field: Field, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(title, text: text, prompt: Text(hint))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: field)
                .accessibilityIdentifier(identifier)
            if let key = fieldErrorKey(for: field), let message = viewModel.fieldErrors[key] { fieldError(message) }
        }
    }

    private func fieldErrorKey(for field: Field) -> String? {
        switch field {
        case .server: return "server"
        case .username: return "username"
        default: return nil
        }
    }

    private func fieldError(_ message: String) -> some View {
        Text(message).font(.caption).foregroundStyle(.red)
    }

    private func connect() {
        if viewModel.requiresHTTPConfirmation {
            showingHTTPConfirmation = true
        } else {
            Task { await viewModel.connect() }
        }
    }
}
