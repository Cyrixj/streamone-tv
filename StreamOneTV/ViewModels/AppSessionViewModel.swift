import Foundation
import Combine

@MainActor
final class AppSessionViewModel: ObservableObject {
    @Published private(set) var service: (any XtreamServicing)?
    @Published private(set) var account: XtreamAccount?
    @Published private(set) var liveViewModel: LiveTVViewModel?
    @Published private(set) var playlistManager: PlaylistManager?
    @Published private(set) var loginNotice: String?

    let credentialStore: CredentialStoring

    init(credentialStore: CredentialStoring = KeychainCredentialStore()) {
        self.credentialStore = credentialStore
    }

    func beginSession(service: any XtreamServicing, account: XtreamAccount) {
        let manager = PlaylistManager(service: service)
        let filtered = PlaylistAwareService(base: service, manager: manager)
        playlistManager = manager
        self.service = filtered
        self.account = account
        liveViewModel = LiveTVViewModel(service: filtered)
        loginNotice = nil
    }

    func disconnect() {
        playlistManager?.stop()
        playlistManager = nil
        service = nil
        account = nil
        liveViewModel = nil
        do {
            try credentialStore.delete()
            loginNotice = "Disconnected. Saved provider credentials were removed."
        } catch {
            loginNotice = "Disconnected, but the saved login could not be removed from Keychain."
        }
    }
}
