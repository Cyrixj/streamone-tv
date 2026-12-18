import SwiftUI

struct HomeShelfItem: Identifiable, Sendable {
    let id: String
    let kind: PlaylistKind
    let targetID: String
    let title: String
    let artwork: URL?
    var progress: Double? = nil
    var backdrop: URL? = nil
}

private struct HomeLibrarySlice: Sendable {
    var saved: [String: HomeShelfItem] = [:]
    var added: [HomeShelfItem] = []

    mutating func consider(id: String, title: String, artwork: URL?, date: Date?, backdrop: URL? = nil,
                           kind: PlaylistKind, wanted: Set<String>, dated: inout [(Date, HomeShelfItem)]) {
        guard wanted.contains(id) || date != nil else { return }
        let item = HomeShelfItem(id: kind.key(id), kind: kind, targetID: id, title: title, artwork: artwork, backdrop: backdrop)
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
    @Published private(set) var featuredBackdrop: URL?
    private let service: any XtreamServicing
    private let scope: String
    private var slices: [PlaylistKind: HomeLibrarySlice] = [:]
    private var featureBackdrops: [String: URL] = [:]

    init(service: any XtreamServicing) {
        self.service = service
        scope = service.accountScope
    }

    func loadFeaturedBackdrop(_ item: HomeShelfItem?) async {
        featuredBackdrop = nil
        guard let item else { return }
        if let url = item.backdrop ?? featureBackdrops[item.id] { featuredBackdrop = url; return }
        let url: URL?
        do {
            switch item.kind {
            case .movies: url = try await service.fetchVODDetails(movieID: item.targetID).backdropURL
            case .series: url = try await service.fetchSeriesDetails(seriesID: item.targetID).backdropURL
            case .live: return
            }
        } catch { return }
        guard !Task.isCancelled, let url else { return }
        if featureBackdrops.count >= 8 { featureBackdrops.removeAll() }
        featureBackdrops[item.id] = url
        featuredBackdrop = url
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
                        result.consider(id: row.id, title: row.name, artwork: row.posterURL, date: row.addedAt, backdrop: row.backdropURL,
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
                                     artwork: item.artwork, progress: record.position / record.duration, backdrop: item.backdrop)
            }.prefix(24).map { $0 }
        } catch {
            // An unavailable shelf must never block navigation to the other sections.
        }
    }
}

struct PremiumHomeView: View {
    @Environment(\.streamPalette) private var palette
    @EnvironmentObject private var themeArtwork: StreamThemeArtwork
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue
    @StateObject private var model: HomeShelfModel
    @State private var shelfRevision = 0
    @FocusState private var focusedShelfItem: String?
    @ObservedObject var playlist: PlaylistManager
    let open: (PlaylistKind, String?, String?) -> Void
    let openLive: () -> Void

    init(service: any XtreamServicing, playlist: PlaylistManager,
         open: @escaping (PlaylistKind, String?, String?) -> Void, openLive: @escaping () -> Void) {
        _model = StateObject(wrappedValue: HomeShelfModel(service: service))
        self.playlist = playlist
        self.open = open
        self.openLive = openLive
    }

    var body: some View {
        Group {
            if palette.isStreamNit { streamNitHome }
            else { glassHome }
        }
        .task(id: shelfRevision) { await model.load(.live) }
        .task(id: shelfRevision) { await model.load(.movies) }
        .task(id: shelfRevision) { await model.load(.series) }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistChanged)) { notification in
            if notification.object as? String == playlist.scope { shelfRevision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .streamOnePlaylistFavoritesChanged)) { notification in
            if notification.object as? String == playlist.scope { shelfRevision += 1 }
        }
    }

    private var streamNitHome: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    recentlyWatched.id("recently-watched")
                    streamNitShelf("Recently Added Movies", items: model.addedMovies)
                    VStack(alignment: .leading, spacing: 40) {
                        streamNitShelf("Continue Watching", items: model.continuing)
                        streamNitShelf("Favorite Channels", items: model.favoriteChannels)
                        streamNitShelf("Recently Added Series", items: model.addedSeries)
                        streamNitShelf("Favorite Movies", items: model.favoriteMovies)
                        streamNitShelf("Favorite Series", items: model.favoriteSeries)
                        customGroups
                    }
                    .padding(.top, model.addedMovies.isEmpty ? 0 : 94)
                }
                .padding(.horizontal, 90)
                .padding(.top, 14)
                .padding(.bottom, 60)
            }
            .onChange(of: model.recentChannels.first?.id) { id in
                if id != nil, focusedShelfItem == nil || focusedShelfItem == "recent-start" {
                    scroll.scrollTo("recently-watched", anchor: .top)
                }
            }
        }
        .defaultFocus($focusedShelfItem, "recent-start")
        .accessibilityIdentifier("streamNitHome")
    }

    private var recentlyWatched: some View {
        let recentChannels = model.recentChannels.filter { !StreamNitStyle.isSeparator($0.title) }
        return VStack(alignment: .leading, spacing: 18) {
            Text("Recently Watched").font(StreamNitStyle.font(32, bold: true))
            if recentChannels.isEmpty {
                Button(action: openLive) { Label("Browse Live TV", systemImage: "tv") }
                    .buttonStyle(StreamFocusStyle())
                    .focused($focusedShelfItem, equals: "recent-start")
                Spacer(minLength: 0)
            } else {
                streamNitItems(recentChannels, shelf: "Recently Watched", initialID: recentChannels.first?.id)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 300, alignment: .top)
        .background { StreamNitPanel(radius: 48) }
        .accessibilityIdentifier("streamNitRecentlyWatched")
    }

    @ViewBuilder
    private func streamNitShelf(_ title: String, items: [HomeShelfItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 17) {
                Text(title).font(StreamNitStyle.font(32, bold: true))
                streamNitItems(items, shelf: title)
            }
        }
    }

    private func streamNitItems(_ items: [HomeShelfItem], shelf: String, initialID: String? = nil) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 35) {
                ForEach(items.filter { $0.kind != .live || !StreamNitStyle.isSeparator($0.title) }) { item in
                    Button { open(item.kind, item.targetID, item.progress == nil ? nil : item.id) } label: {
                        if item.kind == .live {
                            let title = StreamNitStyle.displayName(item.title)
                            VStack(spacing: 12) {
                                StreamArtwork(title: title, url: item.artwork, fill: false)
                                    .frame(width: 250, height: 150)
                                    .background(palette.raised, in: RoundedRectangle(cornerRadius: 34))
                                    .clipShape(RoundedRectangle(cornerRadius: 34))
                                    .overlay { RecentChannelFocus() }
                                Text(title).font(StreamNitStyle.font(23, bold: true)).lineLimit(1)
                            }
                        } else {
                            ZStack(alignment: .bottom) {
                                ChannelLogoImage(url: item.artwork, fill: true, placeholderTitle: item.title, maximumPixelSize: 780)
                                    .frame(width: 260, height: 390)
                                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.title).font(StreamNitStyle.font(23, bold: true)).lineLimit(2)
                                    if let progress = item.progress {
                                        ProgressView(value: progress).tint(palette.accent)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(18)
                            }
                            .frame(width: 260, height: 390)
                            .clipShape(RoundedRectangle(cornerRadius: 30))
                        }
                    }
                    .buttonStyle(StreamNitButtonStyle(radius: item.kind == .live ? 34 : 30, outline: item.kind != .live))
                    .focused($focusedShelfItem, equals: item.id == initialID ? "recent-start" : shelf + ":" + item.id)
                    .accessibilityLabel(item.kind == .live ? StreamNitStyle.displayName(item.title) : item.title)
                    .accessibilityIdentifier("home-item-" + item.id)
                }
            }
        }
        .focusSection()
    }

    @ViewBuilder private var customGroups: some View {
        if !playlist.rules.groups.isEmpty {
            StreamSectionHeading(title: "Custom Groups")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(playlist.rules.groups.sorted { $0.order < $1.order }, id: \.id) { group in
                        Button(group.name) { open(.live, "custom-" + group.id, nil) }
                            .buttonStyle(StreamFocusStyle())
                    }
                }
                .padding(8)
            }
        }
    }

    private var glassHome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                hero
                shelf("Continue Watching", items: model.continuing)
                shelf("Recently Watched Channels", items: model.recentChannels)
                shelf("Favourite Channels", items: model.favoriteChannels)
                shelf("Recently Added Movies", items: model.addedMovies)
                shelf("Recently Added Series", items: model.addedSeries)
                shelf("Favourite Movies", items: model.favoriteMovies)
                shelf("Favourite Series", items: model.favoriteSeries)
                customGroups
            }
            .padding(.horizontal, 58)
            .padding(.vertical, 24)
        }
    }

    private var hero: some View {
        let feature = model.continuing.first ?? model.addedMovies.first ?? model.addedSeries.first
        let artwork = model.featuredBackdrop ?? feature?.backdrop ?? feature?.artwork
        let selection = StreamArtworkSelection(url: artwork, appearance: appearance)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                LinearGradient(colors: [palette.surface, palette.glow.opacity(0.75)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                if let artwork {
                    ChannelLogoImage(url: artwork, fill: true, showsPlaceholder: false, maximumPixelSize: 1200)
                        .frame(width: geo.size.width * 0.70, height: geo.size.height)
                        .clipped()
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: 0),
                                .init(color: .clear, location: 0.04), .init(color: .black, location: 0.52)],
                                startPoint: .leading, endPoint: .trailing)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .allowsHitTesting(false)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("STREAMNIT").font(.caption.weight(.semibold)).tracking(2)
                        .foregroundStyle(palette.accent)
                    Text(feature?.title ?? "Your viewing space").font(.system(size: 48, weight: .semibold))
                        .lineLimit(2)
                    Text(feature == nil ? "Live television, movies and series in one place." :
                         (feature?.progress == nil ? "Recently Added" : "Continue Watching"))
                        .font(.callout).foregroundStyle(StreamDesign.muted)
                    HStack(spacing: 14) {
                        if let feature {
                            Button {
                                open(feature.kind, feature.targetID, feature.progress == nil ? nil : feature.id)
                            } label: {
                                Label(feature.progress == nil ? "View Details" : "Resume", systemImage: "play.fill")
                            }.buttonStyle(StreamFocusStyle())
                        }
                        Button(action: openLive) { Label("Browse Live TV", systemImage: "tv") }
                            .buttonStyle(StreamFocusStyle())
                    }
                }
                .frame(maxWidth: geo.size.width * 0.56, alignment: .leading)
                .padding(32)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26))
        }
        .frame(height: 340)
        .task(id: feature?.id) { await model.loadFeaturedBackdrop(feature) }
        .task(id: selection) { await themeArtwork.update(url: selection.url, enabled: selection.adaptive) }
    }

    @ViewBuilder
    private func shelf(_ title: String, items: [HomeShelfItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                StreamSectionHeading(title: title)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(items) { item in
                            Button { open(item.kind, item.targetID, item.progress == nil ? nil : item.id) } label: {
                                if item.kind == .live {
                                    HStack(spacing: 12) {
                                        StreamArtwork(title: item.title, url: item.artwork, fill: false)
                                            .frame(width: 72, height: 48).clipShape(RoundedRectangle(cornerRadius: 9))
                                        Text(item.title).font(.callout.weight(.medium)).lineLimit(2)
                                            .frame(width: 140, alignment: .leading)
                                    }
                                    .frame(height: 72)
                                } else {
                                    StreamPoster(title: item.title, artwork: item.artwork, progress: item.progress)
                                }
                            }
                            .buttonStyle(StreamFocusStyle(compact: true))
                        }
                    }
                    .padding(8)
                }
            }
        }
    }
}

private struct RecentChannelFocus: View {
    @Environment(\.isFocused) private var focused
    var body: some View {
        RoundedRectangle(cornerRadius: 34)
            .strokeBorder(.white.opacity(focused ? 0.48 : 0), lineWidth: 2)
            .allowsHitTesting(false)
    }
}
