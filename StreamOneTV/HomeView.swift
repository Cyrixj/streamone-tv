import SwiftUI

struct HomeView: View {
    @StateObject private var session = AppSessionViewModel()

    var body: some View {
        Group {
            if let service = session.service, let account = session.account {
                TabView {
                    LiveTVView(service: service, account: account, onDisconnect: session.disconnect)
                        .tabItem { Label("Live TV", systemImage: "tv") }
                    MediaLibraryView(kind: .movies, service: service)
                        .tabItem { Label("Movies", systemImage: "film") }
                    MediaLibraryView(kind: .series, service: service)
                        .tabItem { Label("Series", systemImage: "rectangle.stack") }
                    EPGGuideView(service: service)
                        .tabItem { Label("Guide", systemImage: "list.bullet.rectangle") }
                    GlobalSearchView(service: service)
                        .tabItem { Label("Search", systemImage: "magnifyingglass") }
                }
            } else {
                LoginView(
                    viewModel: LoginViewModel(credentialStore: session.credentialStore) { service, account in
                        session.beginSession(service: service, account: account)
                    },
                    notice: session.loginNotice
                )
            }
        }
        .onAppear(perform: configureUITestSession)
    }

    private func configureUITestSession() {
        #if STREAMONE_UI_TESTING
        guard ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_AUTHENTICATED"] == "1", session.service == nil else { return }
        session.beginSession(
            service: UITestXtreamService(),
            account: XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
        )
        #endif
    }
}

#if STREAMONE_UI_TESTING
private struct UITestXtreamService: XtreamServicing {
    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-news", name: "News"), LiveCategory(id: "test-sports", name: "Sports")]
    }

    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        [
            LiveChannel(id: "test-1", name: "Test Channel One", categoryID: "test-news"),
            LiveChannel(id: "test-2", name: "Test Channel Two", categoryID: "test-sports")
        ]
    }
}
#endif
