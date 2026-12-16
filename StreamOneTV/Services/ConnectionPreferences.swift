import Foundation
import CryptoKit

enum StartupSection: String, CaseIterable, Identifiable {
    case home, live, last
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Home"
        case .live: return "Live TV"
        case .last: return "Last visited"
        }
    }
}

enum ConnectionPreferences {
    static let startupKey = "StreamOneTV.startupSection"
    static let lastSectionKey = "StreamOneTV.lastSection"
    static let compactLiveKey = "StreamOneTV.compactLive"
    static let liveGridKey = "StreamOneTV.liveGrid"
    static let playbackModeKey = "StreamOneTV.playbackMode"

    private static func acknowledgementKey(_ server: XtreamServerURL) -> String {
        let digest = SHA256.hash(data: Data(server.baseURL.absoluteString.utf8))
        return "StreamOneTV.httpAcknowledged." + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func acknowledged(_ server: XtreamServerURL, defaults: UserDefaults = .standard) -> Bool {
        !server.usesInsecureHTTP || defaults.bool(forKey: acknowledgementKey(server))
    }

    static func acknowledge(_ server: XtreamServerURL, defaults: UserDefaults = .standard) {
        guard server.usesInsecureHTTP else { return }
        defaults.set(true, forKey: acknowledgementKey(server))
    }
}
