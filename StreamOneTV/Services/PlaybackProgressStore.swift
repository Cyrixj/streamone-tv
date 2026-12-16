import Foundation

extension Notification.Name {
    static let streamOneAccountDataCleared = Notification.Name("StreamOneTV.accountDataCleared")
    static let streamOnePlaybackHistoryUpdated = Notification.Name("StreamOneTV.playbackHistoryUpdated")
}

struct PlaybackProgressRecord: Codable, Identifiable, Hashable, Sendable {
    let mediaID: String
    let parentID: String?
    let title: String
    let kind: String
    let position: Double
    let duration: Double
    let updatedAt: Date

    var id: String { mediaID }
    var remainingTime: Double { max(0, duration - position) }
}

@MainActor
struct PlaybackProgressStore {
    let accountScope: String
    private let storageKey: String
    private let defaults: UserDefaults

    init(accountScope: String, defaults: UserDefaults = .standard) {
        self.accountScope = accountScope
        storageKey = "StreamOneTV.playbackProgress.v1.\(accountScope)"
        self.defaults = defaults
    }

    func records() -> [PlaybackProgressRecord] {
        guard let data = defaults.data(forKey: storageKey),
              let records = try? JSONDecoder().decode([PlaybackProgressRecord].self, from: data) else { return [] }
        return records.sorted { $0.updatedAt > $1.updatedAt }
    }

    func record(for mediaID: String) -> PlaybackProgressRecord? {
        records().first { $0.mediaID == mediaID }
    }

    func save(mediaID: String, parentID: String? = nil, title: String, kind: String, position: Double, duration: Double) {
        let safePosition = position.isFinite ? max(0, position) : 0
        let safeDuration = duration.isFinite ? max(0, duration) : 0
        let newRecord = PlaybackProgressRecord(
            mediaID: mediaID,
            parentID: parentID,
            title: title,
            kind: kind,
            position: safePosition,
            duration: safeDuration,
            updatedAt: Date()
        )
        var updated = records().filter { $0.mediaID != mediaID }
        updated.insert(newRecord, at: 0)
        if updated.count > 200 { updated = Array(updated.prefix(200)) }
        guard let data = try? JSONEncoder().encode(updated) else { return }
        defaults.set(data, forKey: storageKey)
    }

    func remove(mediaID: String) {
        let updated = records().filter { $0.mediaID != mediaID }
        guard let data = try? JSONEncoder().encode(updated) else { return }
        defaults.set(data, forKey: storageKey)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }
}

struct PlaybackPreferences: Codable, Hashable, Sendable {
    var audioTrackIdentifier: String?
    var subtitleTrackIdentifier: String?
    var subtitlesDisabled: Bool

    static let defaults = PlaybackPreferences(audioTrackIdentifier: nil, subtitleTrackIdentifier: nil, subtitlesDisabled: false)
}

@MainActor
struct PlaybackPreferencesStore {
    private let storageKey: String
    private let defaults: UserDefaults

    init(accountScope: String, defaults: UserDefaults = .standard) {
        storageKey = "StreamOneTV.playbackPreferences.v1.\(accountScope)"
        self.defaults = defaults
    }

    func load() -> PlaybackPreferences {
        guard let data = defaults.data(forKey: storageKey),
              let preferences = try? JSONDecoder().decode(PlaybackPreferences.self, from: data) else {
            return .defaults
        }
        return preferences
    }

    func save(audioTrackIdentifier: String?) {
        var preferences = load()
        preferences.audioTrackIdentifier = audioTrackIdentifier
        persist(preferences)
    }

    func saveSubtitle(trackIdentifier: String?) {
        var preferences = load()
        preferences.subtitleTrackIdentifier = trackIdentifier
        preferences.subtitlesDisabled = trackIdentifier == nil
        persist(preferences)
    }

    func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private func persist(_ preferences: PlaybackPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
