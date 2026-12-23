import SwiftUI

/// One film in large letters. The cards below change it, or start a channel at once. More shelves follow further down.
struct PhoneHomeView: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var model: HomeShelfModel
    @ObservedObject var details: PhoneDetails
    let open: (PlaylistKind, String, String?, PhoneHomeList?) -> Void
    /// Opens the page of a film or series.
    let show: (PlaylistKind, String) -> Void
    let playFilm: (String) -> Void
    let openLive: () -> Void
    @Environment(\.streamPalette) private var palette
    @AppStorage(PhoneScene.filmPicturesKey) private var filmPictures = false
    @State private var chosenID: String?
    @State private var dim = 0.0

    private var recent: [HomeShelfItem] { model.recentChannels.filter { !StreamNitStyle.isSeparator($0.title) } }
    private var titles: [HomeShelfItem] {
        let continuing = model.continuing
        guard continuing.count < 3 else { return continuing }
        let known = Set(continuing.map { $0.kind.key($0.targetID) })
        return continuing + (model.addedMovies.prefix(6) + model.addedSeries.prefix(3)).filter { !known.contains($0.kind.key($0.targetID)) }
    }
    private var chosen: HomeShelfItem? { titles.first { $0.id == chosenID } ?? titles.first }

    var body: some View {
        let chosen = self.chosen
        let facts = chosen.flatMap { details.facts[PhoneDetails.key($0.kind, $0.targetID)] }
        PhoneStage(dim: $dim) {
            VStack(alignment: .leading, spacing: layout(18)) {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    title(chosen, facts)
                    Spacer(minLength: layout(12)).frame(maxHeight: layout(26))
                    cards(chosen)
                }
                .padding(.top, layout(14))
                // The next heading shows at the bottom edge, so it is clear that there is more.
                .frame(height: layout.size.height - layout(38), alignment: .bottomLeading)
                posters("New movies", model.addedMovies)
                channels("Favourite channels", model.favoriteChannels.filter { !StreamNitStyle.isSeparator($0.title) }, list: .favorites)
                posters("New series", model.addedSeries)
                posters("Favourite movies", model.favoriteMovies)
                posters("Favourite series", model.favoriteSeries)
            }
            .padding(.bottom, layout(84))
        }
        .phoneFullBleed {
            if filmPictures, let chosen { PhoneBackdrop(backdrop: facts?.backdrop, poster: chosen.artwork, waiting: facts == nil) }
            palette.background.opacity(dim)
        }
        .task(id: chosen?.id) { if let chosen { await details.load(chosen.kind, id: chosen.targetID) } }
        .accessibilityIdentifier("phoneHome")
    }

    // MARK: The first screen

    @ViewBuilder private func title(_ item: HomeShelfItem?, _ facts: PhoneFacts?) -> some View {
        if let item {
            let continues = item.progress != nil
            PhoneHero(label: continues ? "Continue watching" : item.kind == .movies ? "New film" : "New series",
                      title: item.title, facts: facts ?? PhoneFacts(), titleSize: 42) {
                if !continues, item.kind == .series {
                    PhonePill(title: "Episodes", icon: "list.bullet", kind: .primary, height: 46) { show(item.kind, item.targetID) }
                        .accessibilityIdentifier("heroPlay")
                } else {
                    PhonePill(title: continues ? "Continue" : "Play", icon: "play.fill", kind: .primary, height: 46) {
                        if continues { open(item.kind, item.targetID, item.id, nil) } else { playFilm(item.targetID) }
                    }
                    .accessibilityIdentifier("heroPlay")
                }
                PhoneRoundButton(title: "About this title", icon: "info", size: 46) { show(item.kind, item.targetID) }
                    .accessibilityIdentifier("heroInfo")
            }
        } else {
            VStack(alignment: .leading, spacing: layout(16)) {
                StreamNitLogo(size: layout(52))
                PhonePill(title: "Browse Live TV", icon: "tv", kind: .primary, height: 50, action: openLive)
            }
        }
    }

    private func cards(_ chosen: HomeShelfItem?) -> some View {
        let first = titles.prefix(3), rest = titles.dropFirst(3)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .bottom, spacing: layout(13)) {
                ForEach(Array(first)) { card($0, on: $0.id == chosen?.id) }
                ForEach(recent.prefix(12)) { channelCard($0) }
                ForEach(Array(rest)) { card($0, on: $0.id == chosen?.id) }
            }
            .padding(.leading, layout(10)).padding(.trailing, layout.contentTrailing)
            .frame(height: layout(138), alignment: .bottom)
        }
        .padding(.leading, -layout(10))
    }

    private func card(_ item: HomeShelfItem, on: Bool) -> some View {
        let width = layout(on ? 172 : 142), radius = layout(20)
        let wide = details.facts[PhoneDetails.key(item.kind, item.targetID)]?.backdrop
        return Button {
            if on {
                if item.progress != nil { open(item.kind, item.targetID, item.id, nil) } else { show(item.kind, item.targetID) }
            } else {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { chosenID = item.id }
            }
        } label: {
            VStack(alignment: .leading, spacing: layout(8)) {
                StreamArtwork(title: "", url: wide ?? item.artwork)
                    .frame(width: width, height: width * 0.59)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let progress = item.progress {
                            PhoneProgressLine(value: progress).padding(.horizontal, layout(12)).padding(.bottom, layout(10))
                                .shadow(color: .black.opacity(0.6), radius: 4)
                        }
                    }
                    .overlay { if on { PhoneChosenEdge(radius: radius) } }
                Text(PhoneTitle.split(item.title).name).phoneFont(13).lineLimit(1).opacity(on ? 1 : 0.84)
                    .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("home-" + item.id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func channelCard(_ item: HomeShelfItem) -> some View {
        let name = StreamNitStyle.nameAndTag(item.title).name
        return Button { open(.live, item.targetID, nil, .recent) } label: {
            VStack(alignment: .leading, spacing: layout(8)) {
                ChannelTile(name: name, url: item.artwork, width: layout(118), height: layout(84), radius: layout(20), textSize: layout(18))
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(Color(red: 1, green: 0.29, blue: 0.33)).frame(width: layout(8), height: layout(8))
                            .padding(layout(3)).background(.black.opacity(0.35), in: Circle()).padding(layout(7))
                    }
                Text(name).phoneFont(13).lineLimit(1).opacity(0.84).frame(width: layout(118), alignment: .leading)
            }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(StreamNitStyle.displayName(item.title))
        .accessibilityIdentifier("home-" + item.id)
    }

    // MARK: Further down

    private func shelf<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: layout(9)) {
            Text(title).phoneFont(18)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: layout(11), content: content)
                    .padding(.trailing, layout.contentTrailing)
            }
        }
    }

    @ViewBuilder private func channels(_ title: String, _ items: [HomeShelfItem], list: PhoneHomeList) -> some View {
        if !items.isEmpty {
            shelf(title) {
                ForEach(items) { item in
                    Button { open(.live, item.targetID, nil, list) } label: {
                        ChannelTile(name: StreamNitStyle.nameAndTag(item.title).name, url: item.artwork,
                                    width: layout(124), height: layout(72), radius: layout(22), textSize: layout(19))
                    }
                    .buttonStyle(PhonePressStyle())
                    .accessibilityLabel(StreamNitStyle.displayName(item.title))
                    .accessibilityIdentifier("home-" + item.id)
                }
            }
        }
    }

    @ViewBuilder private func posters(_ title: String, _ items: [HomeShelfItem]) -> some View {
        if !items.isEmpty {
            shelf(title) {
                ForEach(items) { item in
                    Button { open(item.kind, item.targetID, nil, nil) } label: {
                        PhonePoster(title: item.title, url: item.artwork).frame(width: layout(108))
                    }
                    .buttonStyle(PhonePressStyle())
                    .accessibilityIdentifier("shelf-" + item.id)
                }
            }
        }
    }
}

struct PhonePoster: View {
    @Environment(\.phoneLayout) private var layout
    let title: String
    let url: URL?
    var favorite = false
    var body: some View {
        VStack(alignment: .leading, spacing: layout(6)) {
            Color.clear
                .aspectRatio(2 / 2.9, contentMode: .fit)
                .overlay { StreamArtwork(title: title, url: url) }
                .clipShape(RoundedRectangle(cornerRadius: layout(19), style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if favorite {
                        Image(systemName: "heart.fill").font(.system(size: layout(14)))
                            .padding(layout(9)).shadow(color: .black.opacity(0.6), radius: 3)
                    }
                }
            Text(PhoneTitle.split(title).name).phoneFont(14).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
