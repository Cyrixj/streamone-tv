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
    private let authenticate: ProviderAuthenticator
    private let onAuthenticated: (any XtreamServicing, XtreamAccount) -> Void

    init(
        credentialStore: CredentialStoring,
        authenticate: @escaping ProviderAuthenticator = authenticateProvider,
        onAuthenticated: @escaping (any XtreamServicing, XtreamAccount) -> Void
    ) {
        self.credentialStore = credentialStore
        self.authenticate = authenticate
        self.onAuthenticated = onAuthenticated
        if let saved = try? credentialStore.load() {
            serverAddress = saved.serverURL
            username = saved.username
            password = saved.password
            rememberLogin = true
        }
    }

    func connect() async {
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
        isConnecting = true
        defer { isConnecting = false }

        let credentials = ProviderCredentials(
            serverURL: server.baseURL.absoluteString,
            username: trimmedUsername,
            password: password
        )

        do {
            let (service, account) = try await authenticate(credentials)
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
            onAuthenticated(service, account)
        } catch let error as XtreamAPIError {
            errorMessage = error.localizedDescription
        } catch is CredentialStoreError {
            errorMessage = "Keychain could not update the saved login. Check your Remember Login setting and try again."
        } catch {
            errorMessage = XtreamAPIError.connectionFailed.localizedDescription
        }
    }
}
