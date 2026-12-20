import SwiftUI

@main
struct StreamNitPhoneApp: App {
    init() {
        MetalPlayer.makeBackend = { PhoneMetalBackend(url: $0, isLive: $1, startPosition: $2) }
    }

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
        }
    }
}
