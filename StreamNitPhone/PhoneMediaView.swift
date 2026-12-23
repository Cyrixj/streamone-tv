import SwiftUI

/// The films or the series. The overview is one large picture with posters below it, and a group is a wall of posters.
struct PhoneLibraryView: View {
    /// A poster at the bottom of the overview. A half-watched one continues.
    private struct Entry: Identifiable {
        let item: MediaLibraryItem
        var record: PlaybackProgressRecord? = nil
        var id: String { item.id }
    }

    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: MediaLibraryViewModel
    @ObservedObject var details: PhoneDetails
    let open: (MediaLibraryItem) -> Void
    let play: (MediaLibraryItem) -> Void
    let resume: (PlaybackProgressRecord) -> Void
    @State private var chosenID: String?
    @State private var dim = 0.0

    private var kind: PlaylistKind { viewModel.kind == .movies ? .movies : .series }
    private var entries: [Entry] {
        var known = Set<String>()
        var entries: [Entry] = []
        for record in viewModel.continueWatching.prefix(12) {
            guard let item = viewModel.item(forID: record.parentID ?? String(record.mediaID.dropFirst("movies:".count))),
                  known.insert(item.id).inserted else { continue }
            entries.append(Entry(item: item, record: record))
        }
        // Some providers do not say when a film was added.
        let added = viewModel.recentlyAddedIDs.isEmpty ? Array(viewModel.visibleItems.prefix(18)) : viewModel.recentlyAddedIDs.compactMap { viewModel.item(forID: $0) }
        for item in added where known.insert(item.id).inserted { entries.append(Entry(item: item)) }
        return entries
    }

    var body: some View {
        let entries = viewModel.isOverview ? self.entries : []
        let chosen = entries.first { $0.id == chosenID } ?? entries.first
        let facts = chosen.flatMap { details.facts[PhoneDetails.key(kind, $0.id)] }
        VStack(alignment: .leading, spacing: layout(8)) {
            groups
            if viewModel.isLoading && viewModel.page.totalCount == 0 {
                PhoneNotice(text: "Loading \(viewModel.kind.title.lowercased())…", loading: true)
            } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
                PhoneNotice(text: error) { Task { await viewModel.load() } }
            } else if viewModel.visibleItems.isEmpty {
                PhoneNotice(text: viewModel.showingFavorites ? "No favourites yet." : viewModel.categories.isEmpty
                    ? "All groups are hidden. You can show them in Settings, under Channel management." : "Nothing in this category.")
            } else if let chosen {
                overview(entries, chosen: chosen, facts: facts)
            } else {
                PhoneStage(dim: $dim) { grid.padding(.top, layout(4)).padding(.bottom, layout(84)) }
                    .id(viewModel.showingFavorites ? "__favorites__" : viewModel.selectedCategoryID ?? "__all__")
            }
        }
        .phoneFullBleed {
            if let chosen {
                PhoneBackdrop(backdrop: facts?.backdrop, poster: chosen.item.posterURL, waiting: facts == nil, dim: dim)
            } else if let first = viewModel.visibleItems.first {
                // Each group has the colors of its first film.
                PhoneBackdrop(backdrop: nil, poster: first.posterURL, waiting: true, dim: 0.42)
            }
        }
        .task { await viewModel.load() }
        .task(id: chosen?.id) { if let chosen { await details.load(kind, id: chosen.id) } }
        .accessibilityIdentifier("phone-\(viewModel.kind.rawValue)")
    }

    private var groups: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: layout(8)) {
                    PhonePill(title: viewModel.kind == .movies ? "All films" : "All series", kind: viewModel.isOverview ? .chosen : .plain) {
                        viewModel.selectAll()
                    }
                    .id("__all__")
                    PhonePill(title: "Favourites", kind: viewModel.showingFavorites ? .chosen : .plain) { viewModel.selectFavorites() }
                    ForEach(viewModel.categories) { category in
                        PhonePill(title: StreamNitStyle.displayName(category.name),
                                  kind: viewModel.selectedCategoryID == category.id ? .chosen : .plain) { viewModel.selectCategory(category) }
                            .id(category.id)
                            .accessibilityIdentifier("\(viewModel.kind.rawValue)-category-\(category.id)")
                    }
                }
                .padding(.trailing, layout.contentTrailing)
            }
            .onAppear { proxy.scrollTo(viewModel.selectedCategoryID ?? "__all__", anchor: .center) }
        }
        .frame(height: max(44, layout(44)))
        .padding(.top, layout(14))
    }

    // MARK: Overview

    private func overview(_ entries: [Entry], chosen: Entry, facts: PhoneFacts?) -> some View {
        let known = PhoneFacts(chosen.item)
        return PhoneStage(dim: $dim) {
            VStack(alignment: .leading, spacing: layout(12)) {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    PhoneHero(title: chosen.item.title, facts: facts?.completed(by: known) ?? known, titleSize: 36) { buttons(chosen) }
                    Spacer(minLength: layout(8)).frame(maxHeight: layout(24))
                    row(entries, chosen: chosen)
                }
                .frame(height: layout.size.height - layout(14 + 8 + 33) - max(44, layout(44)), alignment: .bottomLeading)
                Text("All \(viewModel.kind.title.lowercased())").phoneFont(18)
                grid
            }
            .padding(.bottom, layout(84))
        }
    }

    @ViewBuilder private func buttons(_ entry: Entry) -> some View {
        if let record = entry.record {
            PhonePill(title: "Continue", icon: "play.fill", kind: .primary, height: 46) { resume(record) }.accessibilityIdentifier("heroPlay")
        } else if viewModel.kind == .movies {
            PhonePill(title: "Play", icon: "play.fill", kind: .primary, height: 46) { play(entry.item) }.accessibilityIdentifier("heroPlay")
        } else {
            PhonePill(title: "Episodes", icon: "list.bullet", kind: .primary, height: 46) { open(entry.item) }.accessibilityIdentifier("heroPlay")
        }
        PhoneRoundButton(title: "About this title", icon: "info", size: 46) { open(entry.item) }.accessibilityIdentifier("heroInfo")
        PhoneRoundButton(title: viewModel.isFavorite(entry.item) ? "Remove from favourites" : "Add to favourites",
                         icon: viewModel.isFavorite(entry.item) ? "heart.fill" : "heart", size: 46) { viewModel.toggleFavorite(entry.item) }
    }

    private func row(_ entries: [Entry], chosen: Entry) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .bottom, spacing: layout(12)) {
                ForEach(entries) { entry in
                    let on = entry.id == chosen.id
                    let width = layout(on ? 94 : 81), radius = layout(17)
                    Button {
                        if on { open(entry.item) } else { withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { chosenID = entry.id } }
                    } label: {
                        StreamArtwork(title: entry.item.title, url: entry.item.posterURL)
                            .frame(width: width, height: width * 1.45)
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                            .overlay(alignment: .bottom) {
                                if let record = entry.record {
                                    PhoneProgressLine(value: record.position / record.duration).padding(.horizontal, layout(10)).padding(.bottom, layout(9))
                                        .shadow(color: .black.opacity(0.6), radius: 4)
                                }
                            }
                            .overlay { if on { PhoneChosenEdge(radius: radius) } }
                            .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                    }
                    .buttonStyle(PhonePressStyle())
                    .accessibilityLabel(entry.item.title)
                    .accessibilityIdentifier("\(viewModel.kind.rawValue)-item-\(entry.item.id)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.leading, layout(10)).padding(.trailing, layout.contentTrailing).padding(.bottom, 6)
            .frame(height: layout(94 * 1.45) + 13, alignment: .bottom)
        }
        .padding(.leading, -layout(10))
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: layout(11)), count: layout.posterColumns), spacing: layout(13)) {
            ForEach(viewModel.visibleItems) { item in
                Button { open(item) } label: {
                    PhonePoster(title: item.title, url: item.posterURL, favorite: viewModel.isFavorite(item))
                }
                .buttonStyle(PhonePressStyle())
                .accessibilityIdentifier("\(viewModel.kind.rawValue)-item-\(item.id)")
            }
            if viewModel.page.number + 1 < viewModel.page.pageCount {
                ProgressView().tint(.white).onAppear { viewModel.loadMore() }
            }
        }
        .padding(.trailing, layout.contentTrailing)
    }
}

extension MediaLibraryViewModel {
    var isOverview: Bool { selectedCategoryID == nil && !showingFavorites }
}

/// One film or series. Episodes follow below the description.
struct PhoneMediaPage: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: MediaLibraryViewModel
    let item: MediaLibraryItem
    @ObservedObject var player: PhonePlayer
    let back: () -> Void
    @State private var dim = 0.0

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
    private var facts: PhoneFacts {
        let known = PhoneFacts(item)
        let loaded = viewModel.selectedMovieDetails.map(PhoneFacts.init) ?? viewModel.seriesDetails.map(PhoneFacts.init)
        return loaded?.completed(by: known) ?? known
    }

    var body: some View {
        let facts = self.facts, title = PhoneTitle.split(item.title)
        PhoneStage(dim: $dim) {
            VStack(alignment: .leading, spacing: layout(13)) {
                PhoneRoundButton(title: "Back", icon: "chevron.left", action: back).accessibilityIdentifier("closePage")
                VStack(alignment: .leading, spacing: layout(6)) {
                    Text(title.name).phoneFont(38).lineLimit(2).minimumScaleFactor(0.6).accessibilityIdentifier("mediaTitle")
                    PhoneFactLine(facts: facts, year: facts.year ?? title.year)
                }
                .frame(maxWidth: layout(470), alignment: .leading)
                Text(facts.plot ?? "No description available.")
                    .phoneFont(15, bold: false).lineSpacing(layout(3)).lineLimit(4).foregroundStyle(.white.opacity(0.88))
                    .frame(maxWidth: layout(400), alignment: .leading)
                if let progress {
                    PhoneProgressLine(value: progress.position / progress.duration, color: palette.accent, height: 5)
                        .frame(maxWidth: layout(400))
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
        }
        .phoneFullBleed {
            PhoneBackdrop(backdrop: facts.backdrop, poster: item.posterURL, waiting: viewModel.isLoadingDetails && facts.backdrop == nil, dim: dim)
        }
        .onAppear { if viewModel.selectedItem?.id != item.id || viewModel.detailsError != nil { viewModel.select(item) } }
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
                        PhonePill(title: season.name, kind: viewModel.selectedSeasonNumber == season.number ? .chosen : .plain) { viewModel.selectSeason(season) }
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
            player.showFullscreen()
            return
        }
        player.play(PlaybackQueueItem(id: id, title: item.title, source: source, progressID: id, parentID: nil,
                                      kind: "movies", resumeEnabled: true))
    }

    private func play(_ episode: SeriesEpisode) {
        let index = viewModel.playbackQueueIndex(for: episode)
        if player.item?.id == episode.id {
            player.showFullscreen()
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
                    PhonePill(title: filter.rawValue, kind: viewModel.selectedFilter == filter ? .chosen : .plain) { viewModel.selectedFilter = filter }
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
