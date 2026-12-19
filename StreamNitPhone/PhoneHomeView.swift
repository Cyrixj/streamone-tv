import SwiftUI

struct PhoneHomeView: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var model: HomeShelfModel
    let openSettings: () -> Void
    let open: (PlaylistKind, String, String?, PhoneHomeList?) -> Void
    let openLive: () -> Void

    private var recent: [HomeShelfItem] { model.recentChannels.filter { !StreamNitStyle.isSeparator($0.title) } }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: layout(16)) {
                HStack {
                    StreamNitLogo(size: layout(38))
                    Spacer()
                    PhoneRoundButton(title: "Settings", icon: "slider.horizontal.3", action: openSettings)
                        .accessibilityIdentifier("openSettings")
                }
                .padding(.trailing, layout.contentTrailing)
                if recent.isEmpty {
                    VStack(alignment: .leading, spacing: layout(10)) {
                        Text("Recent channels").phoneFont(18)
                        PhonePill(title: "Browse Live TV", icon: "tv", height: 50, action: openLive)
                    }
                } else {
                    channels("Recent channels", recent, list: .recent)
                }
                wide("Continue watching", model.continuing)
                posters("New movies", model.addedMovies)
                channels("Favourite channels", model.favoriteChannels.filter { !StreamNitStyle.isSeparator($0.title) }, list: .favorites)
                posters("New series", model.addedSeries)
                posters("Favourite movies", model.favoriteMovies)
                posters("Favourite series", model.favoriteSeries)
            }
            .padding(.top, layout(16))
            .padding(.bottom, layout(84))
        }
        .accessibilityIdentifier("phoneHome")
    }

    private func shelf<Content: View>(_ title: String, spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: layout(9)) {
            Text(title).phoneFont(18)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: layout(spacing), content: content)
                    .padding(.trailing, layout.contentTrailing)
            }
        }
    }

    @ViewBuilder private func channels(_ title: String, _ items: [HomeShelfItem], list: PhoneHomeList) -> some View {
        if !items.isEmpty {
            shelf(title, spacing: 11) {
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

    @ViewBuilder private func wide(_ title: String, _ items: [HomeShelfItem]) -> some View {
        if !items.isEmpty {
            shelf(title, spacing: 13) {
                ForEach(items) { item in
                    Button { open(item.kind, item.targetID, item.id, nil) } label: {
                        VStack(alignment: .leading, spacing: layout(7)) {
                            StreamArtwork(title: "", url: item.artwork)
                                .frame(width: layout(212), height: layout(112))
                                .clipShape(RoundedRectangle(cornerRadius: layout(22), style: .continuous))
                                .overlay(alignment: .bottom) {
                                    PhoneProgressLine(value: item.progress ?? 0)
                                        .padding(.horizontal, layout(14)).padding(.bottom, layout(11))
                                        .shadow(color: .black.opacity(0.6), radius: 4)
                                }
                            Text(item.title).phoneFont(15).lineLimit(1).frame(width: layout(212), alignment: .leading)
                        }
                    }
                    .buttonStyle(PhonePressStyle())
                    .accessibilityLabel("Continue \(item.title)")
                    .accessibilityIdentifier("home-" + item.id)
                }
            }
        }
    }

    @ViewBuilder private func posters(_ title: String, _ items: [HomeShelfItem]) -> some View {
        if !items.isEmpty {
            shelf(title, spacing: 11) {
                ForEach(items) { item in
                    Button { open(item.kind, item.targetID, nil, nil) } label: {
                        PhonePoster(title: item.title, url: item.artwork).frame(width: layout(108))
                    }
                    .buttonStyle(PhonePressStyle())
                    .accessibilityIdentifier("home-" + item.id)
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
            Text(title).phoneFont(14).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
