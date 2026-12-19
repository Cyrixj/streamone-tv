import SwiftUI

struct PremiumHomeView: View {
    @Environment(\.streamPalette) private var palette
    @StateObject private var model: HomeShelfModel
    @State private var shelfRevision = 0
    @FocusState private var focusedShelfItem: String?
    // Not observed: the manager reports its progress every 20 seconds, which would redraw every shelf.
    let playlist: PlaylistManager
    @State private var groups: [PlaylistGroup] = []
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
        shelves
        .onReceive(playlist.$rules) { rules in
            let sorted = rules.groups.sorted { $0.order < $1.order }
            if groups != sorted { groups = sorted }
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

    private var shelves: some View {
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
                                ChannelTile(name: StreamNitStyle.nameAndTag(item.title).name, url: item.artwork,
                                            width: 250, height: 150, radius: 34, textSize: 38)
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
        if !groups.isEmpty {
            StreamSectionHeading(title: "Custom Groups")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(groups, id: \.id) { group in
                        Button(group.name) { open(.live, "custom-" + group.id, nil) }
                            .buttonStyle(StreamFocusStyle())
                    }
                }
                .padding(8)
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
