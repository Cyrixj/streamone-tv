import Foundation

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
    static let engineOrderKey = "StreamOneTV.playbackEngineOrder"

}
