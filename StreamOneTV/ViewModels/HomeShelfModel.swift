import Combine
import Foundation

struct HomeShelfItem: Identifiable, Sendable {
    let id: String
    let kind: PlaylistKind
    let targetID: String
    let title: String
    let artwork: URL?
    var progress: Double? = nil
}

private struct HomeLibrarySlice: Sendable {
    var saved: [String: HomeShelfItem] = [:]
    var added: [HomeShelfItem] = []

    mutating func consider(id: String, title: String, artwork: URL?, date: Date?,
                           kind: PlaylistKind, wanted: Set<String>, dated: inout [(Date, HomeShelfItem)]) {
        guard wanted.contains(id) || date != nil else { return }
        let item = HomeShelfItem(id: kind.key(id), kind: kind, targetID: id, title: title, artwork: artwork)
        if wanted.contains(id) { saved[id] = item }
        if let date {
            dated.append((date, item))
            if dated.count >= 48 {
                dated.sort { $0.0 > $1.0 }
                dated.removeLast(dated.count - 24)
            }
        }
    }
}

@MainActor
final class HomeShelfModel: ObservableObject {
    @Published private(set) var continuing: [HomeShelfItem] = []
    @Published private(set) var recentChannels: [HomeShelfItem] = []
    @Published private(set) var favoriteChannels: [HomeShelfItem] = []
    @Published private(set) var favoriteMovies: [HomeShelfItem] = []
    @Published private(set) var favoriteSeries: [HomeShelfItem] = []
    @Published private(set) var addedMovies: [HomeShelfItem] = []
    @Published private(set) var addedSeries: [HomeShelfItem] = []
    private let service: any XtreamServicing
    private let scope: String
    private var slices: [PlaylistKind: HomeLibrarySlice] = [:]

    init(service: any XtreamServicing) {
        self.service = service
        scope = service.accountScope
    }

    func load(_ kind: PlaylistKind) async {
        let favorites = FavoritesStore(accountScope: scope, namespace: kind.rawValue).load()
        let records = PlaybackProgressStore(accountScope: scope).records().filter { $0.kind == kind.rawValue }
        let wanted = favorites.union(records.compactMap { record in
            if kind == .series { return record.parentID }
            let prefix = kind.rawValue + ":"
            return record.mediaID.hasPrefix(prefix) ? String(record.mediaID.dropFirst(prefix.count)) : nil
        })
        if kind == .live && wanted.isEmpty {
            recentChannels = []
            favoriteChannels = []
            return
        }
        do {
            let slice: HomeLibrarySlice
            switch kind {
            case .live:
                let rows = try await service.fetchLiveStreams(categoryID: nil)
                slice = await Task.detached(priority: .utility) {
                    var result = HomeLibrarySlice()
                    for row in rows where wanted.contains(row.id) {
                        result.saved[row.id] = HomeShelfItem(id: kind.key(row.id), kind: kind,
                            targetID: row.id, title: row.name, artwork: row.logoURL)
                    }
                    return result
                }.value
            case .movies:
                let rows = try await service.fetchVODMovies(categoryID: nil)
                slice = await Task.detached(priority: .utility) {
                    var result = HomeLibrarySlice()
                    var dated: [(Date, HomeShelfItem)] = []
                    for row in rows {
                        result.consider(id: row.id, title: row.name, artwork: row.posterURL, date: row.addedAt,
                                        kind: kind, wanted: wanted, dated: &dated)
                    }
                    result.added = dated.sorted { $0.0 > $1.0 }.prefix(24).map { $0.1 }
                    return result
                }.value
            case .series:
                let rows = try await service.fetchSeries(categoryID: nil)
                slice = await Task.detached(priority: .utility) {
                    var result = HomeLibrarySlice()
                    var dated: [(Date, HomeShelfItem)] = []
                    for row in rows {
                        result.consider(id: row.id, title: row.name, artwork: row.posterURL, date: row.addedAt,
                                        kind: kind, wanted: wanted, dated: &dated)
                    }
                    result.added = dated.sorted { $0.0 > $1.0 }.prefix(24).map { $0.1 }
                    return result
                }.value
            }
            guard !Task.isCancelled else { return }
            slices[kind] = slice
            let savedFavorites = favorites.sorted().compactMap { slice.saved[$0] }.prefix(24).map { $0 }
            switch kind {
            case .live:
                favoriteChannels = savedFavorites
                recentChannels = records.prefix(24).compactMap { record in
                    guard record.mediaID.hasPrefix("live:") else { return nil }
                    return slice.saved[String(record.mediaID.dropFirst(5))]
                }
            case .movies:
                favoriteMovies = savedFavorites
                addedMovies = slice.added
            case .series:
                favoriteSeries = savedFavorites
                addedSeries = slice.added
            }
            continuing = PlaybackProgressStore(accountScope: scope).records().compactMap { record in
                guard record.duration > 0, record.remainingTime > 20,
                      let kind = PlaylistKind(rawValue: record.kind), kind != .live else { return nil }
                let prefix = kind.rawValue + ":"
                let target = kind == .series ? record.parentID :
                    (record.mediaID.hasPrefix(prefix) ? String(record.mediaID.dropFirst(prefix.count)) : nil)
                guard let target, let item = slices[kind]?.saved[target] else { return nil }
                return HomeShelfItem(id: record.mediaID, kind: kind, targetID: target, title: record.title,
                                     artwork: item.artwork, progress: record.position / record.duration)
            }.prefix(24).map { $0 }
        } catch {
            // An unavailable shelf must never block navigation to the other sections.
        }
    }
}
