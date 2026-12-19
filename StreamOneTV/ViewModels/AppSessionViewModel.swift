import Foundation
import Combine

typealias ProviderAuthenticator = (ProviderCredentials) async throws -> (any XtreamServicing, XtreamAccount)

func authenticateProvider(_ credentials: ProviderCredentials) async throws -> (any XtreamServicing, XtreamAccount) {
    let service = try XtreamAPIService(serverURL: credentials.serverURL, credentials: credentials)
    let account = try await service.authenticate()
    return (service.configured(for: account), account)
}

@MainActor
final class AppSessionViewModel: ObservableObject {
    enum Restoration: Equatable { case pending, restoring, offline, ready }

    @Published private(set) var service: (any XtreamServicing)?
    @Published private(set) var account: XtreamAccount?
    @Published private(set) var liveViewModel: LiveTVViewModel?
    @Published private(set) var playlistManager: PlaylistManager?
    @Published private(set) var loginNotice: String?
    @Published private(set) var restoration: Restoration = .pending

    let credentialStore: CredentialStoring
    private let authenticate: ProviderAuthenticator
    private var generation = UUID()

    init(credentialStore: CredentialStoring = KeychainCredentialStore(),
         authenticate: @escaping ProviderAuthenticator = authenticateProvider) {
        self.credentialStore = credentialStore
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
                loginNotice = "The provider could not be reached. Your saved login is still on this \(StreamDevice.name)."
                restoration = .offline
            }
        }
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
        restoration = .ready
        do {
            try credentialStore.delete()
            loginNotice = "Disconnected. Saved provider credentials were removed."
        } catch {
            loginNotice = "Disconnected, but the saved login could not be removed from Keychain."
        }
    }
}
