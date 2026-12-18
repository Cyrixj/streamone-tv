import SwiftUI

struct LoginView: View {
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: LoginViewModel
    let notice: String?

    @FocusState private var focusedField: Field?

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
        .tint(palette.accent)
        .onAppear { focusedField = .server }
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
        Task { await viewModel.connect() }
    }
}
