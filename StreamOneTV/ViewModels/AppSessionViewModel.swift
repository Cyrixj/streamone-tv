import Foundation
import Combine

typealias ProviderAuthenticator = (ProviderCredentials) async throws -> (any XtreamServicing, XtreamAccount)

@MainActor
final class AppSessionViewModel: ObservableObject {
    enum Restoration: Equatable { case pending, restoring, httpConsent, offline, ready }

    @Published private(set) var service: (any XtreamServicing)?
    @Published private(set) var account: XtreamAccount?
    @Published private(set) var liveViewModel: LiveTVViewModel?
    @Published private(set) var playlistManager: PlaylistManager?
    @Published private(set) var loginNotice: String?
    @Published private(set) var restoration: Restoration = .pending

    let credentialStore: CredentialStoring
    private let authenticate: ProviderAuthenticator
    private let defaults: UserDefaults
    private var generation = UUID()
    private var savedCredentials: ProviderCredentials?

    init(credentialStore: CredentialStoring = KeychainCredentialStore(), defaults: UserDefaults = .standard,
         authenticate: @escaping ProviderAuthenticator = { credentials in
             let service = try XtreamAPIService(serverURL: credentials.serverURL, credentials: credentials)
             let account = try await service.authenticate()
             return (service.configured(for: account), account)
         }) {
        self.credentialStore = credentialStore
        self.defaults = defaults
        self.authenticate = authenticate
    }

    func restoreSession() async {
        guard restoration == .pending || restoration == .offline else { return }
        let attempt = UUID()
        generation = attempt
        restoration = .restoring
        do {
            guard let credentials = try credentialStore.load() else {
                restoration = .ready
                return
            }
            savedCredentials = credentials
            let server = try XtreamServerURL(credentials.serverURL)
            guard ConnectionPreferences.acknowledged(server, defaults: defaults) else {
                restoration = .httpConsent
                return
            }
            let (service, account) = try await authenticate(credentials)
            guard generation == attempt, !Task.isCancelled else { return }
            beginSession(service: service, account: account)
        } catch {
            guard generation == attempt, !Task.isCancelled else { return }
            if let providerError = error as? XtreamAPIError {
                switch providerError {
                case .authenticationRejected, .accountExpired, .invalidServerAddress:
                    loginNotice = providerError.localizedDescription
                    restoration = .ready
                    return
                default: break
                }
            }
            if error is CredentialStoreError {
                loginNotice = "Saved login could not be read from Keychain."
                restoration = .ready
            } else {
                loginNotice = "The provider could not be reached. Your saved login is still on this Apple TV."
                restoration = .offline
            }
        }
    }

    func confirmSavedHTTP() async {
        guard restoration == .httpConsent, let credentials = savedCredentials,
              let server = try? XtreamServerURL(credentials.serverURL) else { return }
        ConnectionPreferences.acknowledge(server, defaults: defaults)
        restoration = .pending
        await restoreSession()
    }

    func useManualLogin() {
        generation = UUID()
        restoration = .ready
        loginNotice = "Enter your provider details to connect."
    }

    func beginSession(service: any XtreamServicing, account: XtreamAccount) {
        generation = UUID()
        let manager = PlaylistManager(service: service)
        let filtered = PlaylistAwareService(base: service, manager: manager)
        playlistManager = manager
        self.service = filtered
        self.account = account
        liveViewModel = LiveTVViewModel(service: filtered)
        loginNotice = nil
        restoration = .ready
    }

    func disconnect() {
        generation = UUID()
        playlistManager?.stop()
        playlistManager = nil
        service = nil
        account = nil
        liveViewModel = nil
        savedCredentials = nil
        restoration = .ready
        do {
            try credentialStore.delete()
            loginNotice = "Disconnected. Saved provider credentials were removed."
        } catch {
            loginNotice = "Disconnected, but the saved login could not be removed from Keychain."
        }
    }
}
