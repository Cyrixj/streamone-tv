import Foundation
import Combine

/// The login inside an M3U link of an Xtream provider, such as http://server:port/get.php?username=…&password=…
struct ProviderLink: Equatable {
    let server: String
    let username: String
    let password: String

    init?(_ text: String) {
        // Messages often have words around the link.
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let word = words.first(where: { $0.contains("://") }),
              let link = URLComponents(string: word) ?? URLComponents(string: word.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""),
              let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = link.host, !host.isEmpty else { return nil }
        func value(_ name: String) -> String? {
            link.queryItems?.first { $0.name.lowercased() == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let username = value("username"), let password = value("password") else { return nil }
        var server = URLComponents()
        server.scheme = scheme
        server.host = host
        server.port = link.port
        // Some providers are in a folder of their server.
        let folder = link.path.split(separator: "/").dropLast()
        if !folder.isEmpty { server.path = "/" + folder.joined(separator: "/") }
        guard let address = server.string else { return nil }
        self.server = address
        self.username = username
        self.password = password
    }
}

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

    /// Fills in the login from a pasted link, or says why that is not possible.
    func use(link text: String) {
        fieldErrors = [:]
        errorMessage = nil
        guard let link = ProviderLink(text) else {
            errorMessage = text.contains("://")
                ? "This link has no username and password in it. StreamNit needs a link like http://server/get.php?username=…&password=…"
                : "There is no M3U link on the clipboard. Copy the link from your provider first."
            return
        }
        fill(link)
    }

    /// For a link that was put in the server field.
    func splitServerLink() {
        if let link = ProviderLink(serverAddress) { fill(link) }
    }

    private func fill(_ link: ProviderLink) {
        serverAddress = link.server
        username = link.username
        password = link.password
    }

    func connect() async {
        errorMessage = nil
        fieldErrors = [:]
        splitServerLink()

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
