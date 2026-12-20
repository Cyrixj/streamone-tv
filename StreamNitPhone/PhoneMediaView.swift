import SwiftUI

/// The films or the series: categories at the top and posters below.
struct PhoneLibraryView: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: MediaLibraryViewModel
    let open: (MediaLibraryItem) -> Void
    let resume: (PlaybackProgressRecord) -> Void

    private var isOverview: Bool { viewModel.selectedCategoryID == nil && !viewModel.showingFavorites }

    var body: some View {
        VStack(alignment: .leading, spacing: layout(8)) {
            HStack(spacing: layout(16)) {
                Text(viewModel.kind.title).phoneFont(26).fixedSize()
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: layout(8)) {
                            PhonePill(title: "All", kind: isOverview ? .selected : .plain) { viewModel.selectAll() }.id("__all__")
                            PhonePill(title: "Favourites", kind: viewModel.showingFavorites ? .selected : .plain) { viewModel.selectFavorites() }
                            ForEach(viewModel.categories) { category in
                                PhonePill(title: StreamNitStyle.displayName(category.name),
                                          kind: viewModel.selectedCategoryID == category.id ? .selected : .plain) { viewModel.selectCategory(category) }
                                    .id(category.id)
                                    .accessibilityIdentifier("\(viewModel.kind.rawValue)-category-\(category.id)")
                            }
                        }
                        .padding(.trailing, layout.contentTrailing)
                    }
                    .onAppear { proxy.scrollTo(viewModel.selectedCategoryID ?? "__all__", anchor: .center) }
                }
            }
            .frame(height: max(44, layout(44)))
            .padding(.top, layout(16))
            posters
        }
        .overlay(alignment: .bottom) { PhoneBottomFade() }
        .task { await viewModel.load() }
        .accessibilityIdentifier("phone-\(viewModel.kind.rawValue)")
    }

    @ViewBuilder private var posters: some View {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            PhoneNotice(text: "Loading \(viewModel.kind.title.lowercased())…", loading: true)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            PhoneNotice(text: error) { Task { await viewModel.load() } }
        } else if viewModel.visibleItems.isEmpty {
            PhoneNotice(text: viewModel.showingFavorites ? "No favourites yet." : viewModel.categories.isEmpty
                ? "All groups are hidden. You can show them in Settings, under Channel management." : "Nothing in this category.")
        } else {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: layout(12)) {
                    if isOverview {
                        history
                        added
                    }
                    if isOverview, !viewModel.recentlyAddedIDs.isEmpty { Text("All \(viewModel.kind.title.lowercased())").phoneFont(18) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: layout(11)), count: layout.posterColumns), spacing: layout(13)) {
                        ForEach(viewModel.visibleItems) { item in poster(item) }
                        if viewModel.page.number + 1 < viewModel.page.pageCount {
                            ProgressView().tint(.white).onAppear { viewModel.loadMore() }
                        }
                    }
                    .padding(.trailing, layout.contentTrailing)
                }
                .padding(.top, layout(4))
                .padding(.bottom, layout(84))
            }
            .id(viewModel.showingFavorites ? "__favorites__" : viewModel.selectedCategoryID ?? "__all__")
        }
    }

    private func poster(_ item: MediaLibraryItem) -> some View {
        Button { open(item) } label: {
            PhonePoster(title: item.title, url: item.posterURL, favorite: viewModel.isFavorite(item))
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityIdentifier("\(viewModel.kind.rawValue)-item-\(item.id)")
    }

    @ViewBuilder private var history: some View {
        let records = Array(viewModel.continueWatching.prefix(12))
        if !records.isEmpty {
            Text("Continue watching").phoneFont(18)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: layout(11)) {
                    ForEach(records) { record in
                        let id = record.parentID ?? String(record.mediaID.dropFirst("movies:".count))
                        Button { resume(record) } label: {
                            PhonePoster(title: record.title, url: viewModel.item(forID: id)?.posterURL)
                                .overlay(alignment: .bottom) {
                                    PhoneProgressLine(value: record.position / record.duration)
                                        .padding(.horizontal, layout(10)).padding(.bottom, layout(34))
                                }
                                .frame(width: layout(108))
                        }
                        .buttonStyle(PhonePressStyle())
                        .accessibilityLabel("Continue \(record.title)")
                    }
                }
                .padding(.trailing, layout.contentTrailing)
            }
        }
    }

    @ViewBuilder private var added: some View {
        let items = viewModel.recentlyAddedIDs.compactMap { viewModel.item(forID: $0) }
        if !items.isEmpty {
            Text("New").phoneFont(18)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: layout(11)) {
                    ForEach(items) { item in poster(item).frame(width: layout(108)) }
                }
                .padding(.trailing, layout.contentTrailing)
            }
        }
    }
}

/// One film or series. Episodes follow below the description.
struct PhoneMediaPage: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: MediaLibraryViewModel
    let item: MediaLibraryItem
    @ObservedObject var player: PhonePlayer
    let back: () -> Void

    private var backdrop: URL? { viewModel.selectedMovieDetails?.backdropURL ?? viewModel.seriesDetails?.backdropURL }
    private var progress: PlaybackProgressRecord? {
        viewModel.recentPlayback.first { $0.mediaID == "movies:" + item.id && $0.remainingTime > 20 && $0.duration > 0 }
    }
    private var resumesEpisode: Bool { viewModel.continueWatching.contains { $0.parentID == item.id } }
    private var nextEpisode: SeriesEpisode? {
        let episodes = viewModel.selectedSeriesEpisodes
        if let record = viewModel.continueWatching.first(where: { $0.parentID == item.id }),
           let episode = episodes.first(where: { "series:" + $0.id == record.mediaID }) { return episode }
        return episodes.first { !viewModel.watchedEpisodeIDs.contains($0.id) } ?? episodes.first
    }
    private var facts: String {
        let movie = viewModel.selectedMovieDetails
        let series = viewModel.seriesDetails
        let date: String? = movie?.releaseDate ?? series?.releaseDate ?? item.releaseDate
        let genre: String? = movie?.genre ?? series?.genre ?? item.genre
        let runtime: String? = movie?.runtimeDisplay ?? item.runtime
        let rating: String? = movie?.rating ?? series?.rating ?? item.rating
        var parts: [String] = []
        if let date { parts.append(String(date.prefix(4))) }
        if let genre { parts.append(genre) }
        if let runtime { parts.append(runtime) }
        if let rating, !rating.isEmpty { parts.append("Rated " + rating) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            artwork
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: layout(13)) {
                    PhoneRoundButton(title: "Back", icon: "chevron.left", action: back).accessibilityIdentifier("closePage")
                    VStack(alignment: .leading, spacing: layout(6)) {
                        Text(item.title).phoneFont(32).lineLimit(2).minimumScaleFactor(0.7).accessibilityIdentifier("mediaTitle")
                        if !facts.isEmpty { Text(facts).phoneFont(15).foregroundStyle(.white.opacity(0.84)) }
                    }
                    .frame(maxWidth: layout(420), alignment: .leading)
                    Text(viewModel.selectedMovieDetails?.plot ?? viewModel.seriesDetails?.plot ?? item.synopsis ?? "No description available.")
                        .phoneFont(15, bold: false).lineSpacing(layout(3)).lineLimit(4).foregroundStyle(.white.opacity(0.86))
                        .frame(maxWidth: layout(360), alignment: .leading)
                    if let progress {
                        PhoneProgressLine(value: progress.position / progress.duration, color: palette.accent, height: 5)
                            .frame(maxWidth: layout(360))
                    }
                    actions
                    if viewModel.isLoadingDetails, viewModel.kind == .series { ProgressView().tint(.white) }
                    if let error = viewModel.detailsError {
                        HStack(spacing: layout(12)) {
                            Text(error).phoneFont(14, bold: false).foregroundStyle(StreamDesign.muted)
                            PhonePill(title: "Try again") { viewModel.select(item) }
                        }
                    }
                    if viewModel.kind == .series, let details = viewModel.seriesDetails { episodes(details) }
                }
                .padding(.top, layout(20))
                .padding(.bottom, layout(84))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { if viewModel.selectedItem?.id != item.id || viewModel.detailsError != nil { viewModel.select(item) } }
    }

    private var artwork: some View {
        ChannelLogoImage(url: backdrop ?? item.posterURL, fill: true, showsPlaceholder: false, maximumPixelSize: 1200)
            .frame(width: min(layout(520), layout.size.width * 0.62), height: layout.size.height)
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.02), .init(color: .black.opacity(0.9), location: 0.75)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .allowsHitTesting(false)
    }

    private var actions: some View {
        HStack(spacing: layout(10)) {
            if viewModel.kind == .movies {
                PhonePill(title: progress == nil ? "Play" : "Continue", icon: "play.fill", kind: .primary, height: 52) { playMovie(fromStart: false) }
                    .accessibilityIdentifier("playMovie")
                if progress != nil { PhonePill(title: "Start over", height: 52) { playMovie(fromStart: true) } }
            } else if let nextEpisode {
                PhonePill(title: resumesEpisode ? "Continue" : "Play episode \(nextEpisode.episodeNumber ?? "1")", icon: "play.fill",
                          kind: .primary, height: 52) { play(nextEpisode) }
            }
            PhoneRoundButton(title: viewModel.isFavorite(item) ? "Remove from favourites" : "Add to favourites",
                             icon: viewModel.isFavorite(item) ? "heart.fill" : "heart", size: 52) { viewModel.toggleFavorite(item) }
        }
    }

    @ViewBuilder private func episodes(_ details: SeriesDetails) -> some View {
        if details.seasons.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: layout(8)) {
                    ForEach(details.seasons) { season in
                        PhonePill(title: season.name, kind: viewModel.selectedSeasonNumber == season.number ? .selected : .plain) { viewModel.selectSeason(season) }
                            .accessibilityIdentifier("season-\(season.number)")
                    }
                }
                .padding(.trailing, layout.contentTrailing)
            }
            .padding(.top, layout(6))
        }
        LazyVStack(spacing: layout(7)) {
            ForEach(viewModel.selectedSeason?.episodes ?? []) { episode in
                Button { play(episode) } label: { episodeRow(episode) }
                    .buttonStyle(PhonePressStyle())
                    .accessibilityIdentifier("episode-\(episode.id)")
            }
        }
        .padding(.trailing, layout.contentTrailing)
    }

    private func episodeRow(_ episode: SeriesEpisode) -> some View {
        let record = viewModel.recentPlayback.first { $0.mediaID == "series:" + episode.id && $0.duration > 0 && $0.remainingTime > 20 }
        return HStack(spacing: layout(13)) {
            StreamArtwork(title: episode.episodeNumber ?? "", url: episode.artworkURL)
                .frame(width: layout(88), height: layout(50))
                .clipShape(RoundedRectangle(cornerRadius: layout(15), style: .continuous))
                .overlay(alignment: .bottom) {
                    if let record { PhoneProgressLine(value: record.position / record.duration).padding(layout(6)) }
                }
            VStack(alignment: .leading, spacing: layout(1)) {
                Text([episode.episodeNumber, episode.title].compactMap { $0 }.joined(separator: ". ")).phoneFont(16).lineLimit(1)
                if let plot = episode.plot, !plot.isEmpty {
                    Text(plot).phoneFont(14, bold: false).foregroundStyle(.white.opacity(0.74)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: viewModel.watchedEpisodeIDs.contains(episode.id) ? "checkmark" : "play.fill")
                .font(.system(size: layout(14), weight: .bold)).foregroundStyle(.white.opacity(0.74))
        }
        .padding(.leading, layout(6)).padding(.trailing, layout(18))
        .frame(height: layout(62))
        .background { PhoneGloss(RoundedRectangle(cornerRadius: layout(21), style: .continuous), strength: 0.75) }
    }

    private func playMovie(fromStart: Bool) {
        guard let source = try? viewModel.playbackSource(for: item) else {
            player.errorMessage = "This provider did not include a playable movie stream."
            return
        }
        let id = "movies:\(item.id)"
        if fromStart { PlaybackProgressStore(accountScope: viewModel.accountScope).remove(mediaID: id) }
        if player.item?.id == id, !fromStart {
            player.fullscreen = true
            return
        }
        player.play(PlaybackQueueItem(id: id, title: item.title, source: source, progressID: id, parentID: nil,
                                      kind: "movies", resumeEnabled: true))
    }

    private func play(_ episode: SeriesEpisode) {
        let index = viewModel.playbackQueueIndex(for: episode)
        if player.item?.id == episode.id {
            player.fullscreen = true
        } else if let queued = viewModel.playbackQueueItem(at: index, seriesID: item.id) {
            player.play(queued, next: viewModel.nextEpisode(seriesID: item.id))
        } else {
            player.errorMessage = "This provider did not include a playable episode stream."
        }
    }
}

struct PhoneSearchView: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: GlobalSearchViewModel
    /// False while a finger only passes by in the menu, which would open the keyboard each time.
    let takesFocus: Bool
    let open: (PlaylistKind, String, String?, PhoneHomeList?) -> Void
    @FocusState private var typing: Bool

    private var query: String { viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: layout(10)) {
            HStack(spacing: layout(8)) {
                HStack(spacing: layout(9)) {
                    Image(systemName: "magnifyingglass").font(.system(size: layout(16), weight: .semibold)).foregroundStyle(StreamDesign.muted)
                    TextField("", text: $viewModel.searchText, prompt: Text("Channels, films and series").foregroundColor(.white.opacity(0.6)))
                        .phoneFont(16).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        .focused($typing)
                        .onSubmit { viewModel.recordSearch() }
                        .accessibilityIdentifier("searchField")
                    if !viewModel.searchText.isEmpty {
                        Button { viewModel.searchText = ""; typing = true } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: layout(16))).foregroundStyle(StreamDesign.muted)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Clear")
                    }
                }
                .padding(.leading, layout(16)).padding(.trailing, layout(4))
                .frame(height: max(44, layout(46)))
                .background { PhoneGloss(Capsule(), strength: 0.9) }
                ForEach(GlobalSearchFilter.allCases, id: \.self) { filter in
                    PhonePill(title: filter.rawValue, kind: viewModel.selectedFilter == filter ? .selected : .plain) { viewModel.selectedFilter = filter }
                }
            }
            .padding(.top, layout(16))
            .padding(.trailing, layout.contentTrailing)
            results
        }
        .overlay(alignment: .bottom) { PhoneBottomFade() }
        .task { await viewModel.load() }
        .onAppear { if takesFocus, query.isEmpty { typing = true } }
        .onChange(of: takesFocus) { if $0, query.isEmpty { typing = true } }
    }

    @ViewBuilder private var results: some View {
        if query.isEmpty {
            if viewModel.recentSearches.isEmpty {
                PhoneNotice(text: viewModel.isLoading ? "Preparing the search…" : "Type a name to search everything.", loading: viewModel.isLoading)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: layout(8)) {
                        Text("Recent searches").phoneFont(18)
                        ForEach(viewModel.recentSearches, id: \.self) { text in
                            PhonePill(title: text, icon: "clock.arrow.circlepath") { viewModel.useRecentSearch(text) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, layout(84))
                }
            }
        } else if viewModel.visibleResults.isEmpty {
            PhoneNotice(text: viewModel.isLoading ? "Loading your library…" : "Nothing found for “\(query)”.", loading: viewModel.isLoading)
        } else {
            let channels = viewModel.visibleResults.filter { $0.kind == .liveTV && !StreamNitStyle.isSeparator($0.title) }
            let titles = viewModel.visibleResults.filter { $0.kind != .liveTV }
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: layout(12)) {
                    if !channels.isEmpty {
                        Text("Channels").phoneFont(18)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: layout(9)), count: 2), spacing: layout(8)) {
                            ForEach(channels) { channel($0) }
                        }
                    }
                    if !titles.isEmpty {
                        Text("Films and series").phoneFont(18)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: layout(11)), count: layout.posterColumns), spacing: layout(13)) {
                            ForEach(titles) { result in
                                Button { select(result) } label: { PhonePoster(title: result.title, url: result.posterURL) }
                                    .buttonStyle(PhonePressStyle())
                                    .accessibilityIdentifier("result-" + result.id)
                            }
                        }
                    }
                    if viewModel.page.number + 1 < viewModel.page.pageCount {
                        ProgressView().tint(.white).frame(maxWidth: .infinity).onAppear { viewModel.loadMore() }
                    }
                }
                .padding(.trailing, layout.contentTrailing)
                .padding(.bottom, layout(84))
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func channel(_ result: GlobalSearchResult) -> some View {
        let parts = StreamNitStyle.nameAndTag(result.title)
        return Button { select(result) } label: {
            HStack(spacing: layout(12)) {
                ChannelTile(name: parts.name, url: result.posterURL, width: layout(74), height: layout(44), radius: layout(15), textSize: layout(14))
                Text(parts.name).phoneFont(16).lineLimit(1)
                if let tag = parts.tag { Text(tag).phoneFont(10).tracking(1.2).opacity(0.8).lineLimit(1).fixedSize() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, layout(6))
            .frame(height: layout(56))
            .background { PhoneGloss(RoundedRectangle(cornerRadius: layout(20), style: .continuous), strength: 0.75) }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityIdentifier("result-" + result.id)
    }

    private func select(_ result: GlobalSearchResult) {
        typing = false
        viewModel.recordSearch()
        let kind: PlaylistKind
        switch result.kind {
        case .liveTV: kind = .live
        case .movies: kind = .movies
        case .series: kind = .series
        }
        open(kind, result.providerID, nil, nil)
    }
}
