import Foundation
import Combine

@MainActor
final class LoginViewModel: ObservableObject {
    @Published var serverAddress = ""
    @Published var username = ""
    @Published var password = ""
    @Published var rememberLogin = false
    @Published private(set) var isConnecting = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var fieldErrors: [String: String] = [:]

    private let credentialStore: CredentialStoring
    private let onAuthenticated: (any XtreamServicing, XtreamAccount) -> Void

    var usesInsecureHTTP: Bool {
        (try? XtreamServerURL(serverAddress))?.usesInsecureHTTP ?? false
    }

    var requiresHTTPConfirmation: Bool {
        guard let server = try? XtreamServerURL(serverAddress) else { return false }
        return !ConnectionPreferences.acknowledged(server)
    }

    init(
        credentialStore: CredentialStoring,
        onAuthenticated: @escaping (any XtreamServicing, XtreamAccount) -> Void
    ) {
        self.credentialStore = credentialStore
        self.onAuthenticated = onAuthenticated
        if let saved = try? credentialStore.load() {
            serverAddress = saved.serverURL
            username = saved.username
            password = saved.password
            rememberLogin = true
        }
    }

    func connect(confirmedInsecureHTTP: Bool = false) async {
        errorMessage = nil
        fieldErrors = [:]

        let trimmedServer = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedServer.isEmpty { fieldErrors["server"] = "Enter your provider server address." }
        if trimmedUsername.isEmpty { fieldErrors["username"] = "Enter your username." }
        if password.isEmpty { fieldErrors["password"] = "Enter your password." }
        guard fieldErrors.isEmpty else { return }

        let server: XtreamServerURL
        do {
            server = try XtreamServerURL(trimmedServer)
        } catch {
            fieldErrors["server"] = XtreamAPIError.invalidServerAddress.localizedDescription
            return
        }
        guard ConnectionPreferences.acknowledged(server) || confirmedInsecureHTTP else {
            errorMessage = XtreamAPIError.insecureHTTPConfirmationRequired.localizedDescription
            return
        }
        if confirmedInsecureHTTP { ConnectionPreferences.acknowledge(server) }

        isConnecting = true
        defer { isConnecting = false }

        let credentials = ProviderCredentials(
            serverURL: server.baseURL.absoluteString,
            username: trimmedUsername,
            password: password
        )

        do {
            let service = try XtreamAPIService(serverURL: server.baseURL.absoluteString, credentials: credentials)
            let account = try await service.authenticate()
            if rememberLogin {
                do {
                    try credentialStore.save(credentials)
                } catch {
                    errorMessage = "Connected credentials could not be saved to Keychain. Turn off Remember Login and connect again."
                    return
                }
            } else {
                try credentialStore.delete()
            }
            onAuthenticated(service.configured(for: account), account)
        } catch let error as XtreamAPIError {
            errorMessage = error.localizedDescription
        } catch is CredentialStoreError {
            errorMessage = "Keychain could not update the saved login. Check your Remember Login setting and try again."
        } catch {
            errorMessage = XtreamAPIError.connectionFailed.localizedDescription
        }
    }
}
