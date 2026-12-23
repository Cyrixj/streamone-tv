import SwiftUI

/// The channel that plays fills the screen behind the lists. A second tap on it, or on the picture, makes it fullscreen.
struct PhoneLiveView: View {
    static let guideKey = "StreamOneTV.phoneLiveGuide"

    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: LiveTVViewModel
    @ObservedObject var player: PhonePlayer
    /// False while the picture is somewhere else, such as on a Chromecast.
    let videoBehind: Bool
    /// False below the player or a page.
    let active: Bool
    @AppStorage(PhoneLiveView.guideKey) private var showsGuide = false
    @State private var choosesGroup = false
    /// The color of the channel that is offered while nothing plays.
    @State private var glow: Color?

    private var listWidth: CGFloat { min(layout(352), layout.size.width * 0.42) }

    var body: some View {
        VStack(alignment: .leading, spacing: layout(8)) {
            bar.padding(.top, layout(14)).padding(.trailing, layout.contentTrailing)
            if showsGuide {
                PhoneGuideView(viewModel: viewModel, player: player, active: active, select: select)
            } else {
                HStack(alignment: .top, spacing: layout(24)) {
                    PhoneChannelList(viewModel: viewModel, player: player, height: 60, topSpace: layout(2), overPicture: true, select: select)
                        .frame(width: listWidth)
                    stage
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topLeading) { if choosesGroup { groupList } }
        .phoneFullBleed { background }
        .animation(.easeInOut(duration: 0.22), value: choosesGroup)
        .animation(.easeInOut(duration: 0.3), value: player.channel == nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("phoneLive")
    }

    private func select(_ channel: LiveChannel) { player.play(channel, behind: true) }

    // MARK: Groups and views

    private var bar: some View {
        HStack(spacing: layout(9)) {
            PhoneRoundButton(title: "All groups", icon: "line.3.horizontal") { choosesGroup.toggle() }
                .accessibilityIdentifier("openGroups")
            PhoneGroupChips(viewModel: viewModel)
            if showsGuide, player.isLive {
                PhoneRoundButton(title: "Full screen", icon: "arrow.up.left.and.arrow.down.right") { player.showFullscreen() }
                    .accessibilityIdentifier("openFullscreen")
                PhoneRoundButton(title: "Stop", icon: "xmark") { player.stop() }.accessibilityIdentifier("stopPlayback")
            }
            HStack(spacing: 0) {
                viewButton("List", icon: "list.bullet", guide: false)
                viewButton("Guide", icon: "calendar.day.timeline.left", guide: true)
            }
            .background { Capsule().fill(palette.background.opacity(0.34)).overlay { PhoneGloss(Capsule(), strength: 1.15) } }
        }
        .frame(height: max(44, layout(44)))
    }

    private func viewButton(_ title: String, icon: String, guide: Bool) -> some View {
        let on = showsGuide == guide
        return Button { withAnimation(.easeInOut(duration: 0.22)) { showsGuide = guide } } label: {
            Image(systemName: icon).font(.system(size: layout(17), weight: .semibold))
                .foregroundStyle(on ? StreamDesign.ink : .white)
                .frame(width: max(46, layout(48)), height: max(44, layout(44)))
                .background { if on { Capsule().fill(palette.cream) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier(guide ? "showGuide" : "showList")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Every group below each other. The row at the top is quicker for the first ones.
    private var groupList: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { choosesGroup = false }.accessibilityHidden(true)
            PhoneCategoryList(viewModel: viewModel) { choosesGroup = false }
                .padding(.horizontal, layout(8))
                .frame(width: layout(262), height: layout.size.height - layout(14 + 8 + 16) - max(44, layout(44)))
                .clipShape(RoundedRectangle(cornerRadius: layout(28), style: .continuous))
                .background(palette.background.opacity(0.62), in: RoundedRectangle(cornerRadius: layout(28), style: .continuous))
                .phoneBar(radius: layout(28))
                .padding(.top, layout(14 + 8) + max(44, layout(44)))
        }
        .transition(.opacity)
        .accessibilityAction(.escape) { choosesGroup = false }
    }

    // MARK: Beside the list

    @ViewBuilder private var stage: some View {
        if player.isLive, let engine = player.engine {
            PhoneLiveStage(player: player, engine: engine)
                .padding(.trailing, layout.contentTrailing)
                .padding(.bottom, layout(24))
        } else if player.engine == nil, let channel = offered {
            PhoneLiveOffer(channel: channel, seen: viewModel.recentlyWatchedChannelIDs.contains(channel.id),
                           programmes: { await viewModel.programmes(for: $0) }, color: { glow = $0 }, play: { select(channel) })
                .padding(.trailing, layout.contentTrailing)
        } else {
            Spacer(minLength: 0)
        }
    }

    /// What the viewer watched last, or the first channel of the list.
    private var offered: LiveChannel? {
        for id in viewModel.recentlyWatchedChannelIDs.prefix(8) { if let channel = viewModel.channel(id: id) { return channel } }
        return viewModel.visibleChannels.first { !StreamNitStyle.isSeparator($0.name) }
    }

    @ViewBuilder private var background: some View {
        if videoBehind {
            ZStack {
                LinearGradient(stops: [.init(color: .black.opacity(0.74), location: 0), .init(color: .black.opacity(0.52), location: 0.44),
                                       .init(color: .black.opacity(0), location: 0.62)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .black.opacity(0.80), location: 0.06), .init(color: .black.opacity(0.42), location: 0.34),
                                       .init(color: .black.opacity(0), location: 0.52)], startPoint: .bottom, endPoint: .top)
                LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0.08), .init(color: .black.opacity(0), location: 0.30)],
                               startPoint: .top, endPoint: .bottom)
                if showsGuide { Color.black.opacity(0.52) }
            }
        } else if let glow, player.engine == nil {
            ZStack {
                EllipticalGradient(colors: [glow.opacity(0.62), glow.opacity(0)], center: UnitPoint(x: 0.76, y: 0.42),
                                   startRadiusFraction: 0, endRadiusFraction: 0.62)
                EllipticalGradient(colors: [glow.opacity(0.26), glow.opacity(0)], center: UnitPoint(x: 0.1, y: 1),
                                   startRadiusFraction: 0, endRadiusFraction: 0.5)
            }
        }
    }
}

/// The programme next to the list, on the picture itself.
private struct PhoneLiveStage: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @ObservedObject var player: PhonePlayer
    @ObservedObject var engine: PlaybackCoordinator

    private var failed: Bool { if case .failed = engine.state { return true } else { return false } }

    var body: some View {
        let name = StreamNitStyle.nameAndTag(player.channel?.name ?? "").name
        let programme = player.programmes.current
        ZStack(alignment: .bottomLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture { player.showFullscreen() }.accessibilityHidden(true)
            if engine.state == .preparing || engine.state == .buffering {
                ProgressView().controlSize(.large).tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: layout(5)) {
                Text(programme?.title ?? name).phoneFont(28).lineLimit(2).minimumScaleFactor(0.7)
                    .accessibilityIdentifier("liveTitle")
                if failed {
                    Text("\(name) could not be played.").phoneFont(14.5, bold: false).lineLimit(3).foregroundStyle(.white.opacity(0.86)).accessibilityIdentifier("liveFailure")
                } else {
                    HStack(spacing: layout(8)) {
                        if programme != nil { Text(name).lineLimit(1).layoutPriority(1) }
                        if let next = player.programmes.next { Text("Next: \(next.title)").foregroundStyle(.white.opacity(0.76)).lineLimit(1) }
                    }
                    .phoneFont(14.5)
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        if let line = PlayerTimeline.programme(programme, at: context.date) {
                            PhoneProgressLine(value: line.fraction, height: layout(5)).frame(maxWidth: layout(250)).padding(.top, layout(5))
                        }
                    }
                }
                HStack(spacing: layout(9)) {
                    if !failed {
                        PhonePill(title: "Full screen", icon: "arrow.up.left.and.arrow.down.right", kind: .primary, height: 46) { player.showFullscreen() }
                            .accessibilityIdentifier("openFullscreen")
                    } else {
                        PhonePill(title: "Try again", kind: .primary, height: 46) { engine.retry() }
                    }
                    PhoneRoundButton(title: "Stop", icon: "xmark", size: 46) { player.stop() }.accessibilityIdentifier("stopPlayback")
                }
                .padding(.top, layout(9))
            }
            .shadow(color: .black.opacity(0.4), radius: 8, y: 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityElement(children: .contain)
    }
}

/// While nothing plays: one channel, large and in its own color.
private struct PhoneLiveOffer: View {
    @Environment(\.phoneLayout) private var layout
    let channel: LiveChannel
    let seen: Bool
    let programmes: (LiveChannel) async -> [EPGProgram]?
    let color: (Color) -> Void
    let play: () -> Void
    @State private var current: EPGProgram?

    var body: some View {
        let name = StreamNitStyle.nameAndTag(channel.name).name
        VStack(alignment: .leading, spacing: layout(12)) {
            Button(action: play) {
                ChannelTile(name: name, url: channel.logoURL, localData: channel.customLogoData,
                            width: layout(236), height: layout(134), radius: layout(34), textSize: layout(30)) { accent in
                    withAnimation(.easeInOut(duration: 0.5)) { color(accent ?? ChannelTileStyle.placeholder(for: name).tile) }
                }
                .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
            }
            .buttonStyle(PhonePressStyle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: layout(2)) {
                Text(seen ? "Last watched" : "First in this list").phoneFont(14).foregroundStyle(.white.opacity(0.8))
                Text(name).phoneFont(28).lineLimit(1).minimumScaleFactor(0.7)
                Text(current?.title ?? " ").phoneFont(15, bold: false).lineLimit(1).foregroundStyle(.white.opacity(0.86))
            }
            PhonePill(title: "Watch", icon: "play.fill", kind: .primary, height: 46, action: play).accessibilityIdentifier("watchOffered")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, layout(20)).padding(.bottom, layout(18))
        .task(id: channel.id) {
            current = nil
            let loaded = await programmes(channel)
            if !Task.isCancelled { current = loaded?.current() }
        }
    }
}

extension LiveTVViewModel {
    var selectionID: String {
        if showingRecentlyWatched { return "__recent__" }
        if showingFavorites { return "__favorites__" }
        if showingRecentlyAdded { return "__added__" }
        return selectedCategoryID ?? "__all__"
    }

    var selectionTitle: String {
        if showingRecentlyWatched { return "Recent" }
        if showingFavorites { return "Favourites" }
        if showingRecentlyAdded { return "Recently added" }
        return selectedCategoryID.flatMap { id in categories.first { $0.id == id }?.name } ?? "All channels"
    }
}

/// The groups in a row at the top.
private struct PhoneGroupChips: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: LiveTVViewModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: layout(8)) {
                    if !viewModel.recentlyWatchedChannelIDs.isEmpty { chip("Recent", id: "__recent__") { viewModel.selectRecentlyWatched() } }
                    chip("Favourites", id: "__favorites__") { viewModel.selectFavorites() }
                    chip("All channels", id: "__all__") { viewModel.selectAll() }
                    ForEach(viewModel.categories) { category in
                        chip(StreamNitStyle.displayName(category.name), id: category.id) { viewModel.selectCategory(category) }
                    }
                }
                .padding(.horizontal, layout(8))
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: layout(8))
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: layout(28))
                }
            }
            .padding(.leading, -layout(8))
            .onAppear { proxy.scrollTo(viewModel.selectionID, anchor: .center) }
            .onChange(of: viewModel.categories.count) { _ in proxy.scrollTo(viewModel.selectionID, anchor: .center) }
            .onChange(of: viewModel.selectionID) { id in withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) } }
        }
    }

    private func chip(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        PhonePill(title: title, kind: viewModel.selectionID == id ? .chosen : .plain, action: action)
            .id(id)
            .accessibilityIdentifier("category-" + id)
    }
}

private struct PhoneCategoryList: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    @ObservedObject var viewModel: LiveTVViewModel
    let chosen: () -> Void

    private var selectedID: String { viewModel.selectionID }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: layout(2)) {
                    if !viewModel.recentlyWatchedChannelIDs.isEmpty {
                        row("Recent", icon: "clock.arrow.circlepath", id: "__recent__") { viewModel.selectRecentlyWatched() }
                    }
                    row("Favourites", icon: "heart", id: "__favorites__") { viewModel.selectFavorites() }
                    row("All channels", icon: "square.on.square", id: "__all__") { viewModel.selectAll() }
                    if !viewModel.recentlyAddedChannelIDs.isEmpty {
                        row("Recently added", icon: "sparkles", id: "__added__") { viewModel.selectRecentlyAdded() }
                    }
                    ForEach(viewModel.categories) { category in
                        row(category.name, icon: category.id.hasPrefix("custom-") ? "folder" : "line.3.horizontal", id: category.id) {
                            viewModel.selectCategory(category)
                        }
                    }
                }
                .padding(.vertical, layout(8))
            }
            .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
        }
    }

    private func row(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        let parts = StreamNitStyle.nameAndTag(title, isCategory: true)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCode = StreamNitStyle.displayName(title) != trimmed
        let selected = selectedID == id
        return Button { action(); chosen() } label: {
            HStack(spacing: layout(10)) {
                Group {
                    if hasCode { Text(String(trimmed.prefix(2))).phoneFont(11).frame(width: layout(24), height: layout(18))
                        .background((selected ? Color.black.opacity(0.12) : .white.opacity(0.18)), in: RoundedRectangle(cornerRadius: layout(5))) }
                    else { Image(systemName: icon).font(.system(size: layout(15), weight: .semibold)) }
                }
                .frame(width: layout(24))
                Text(parts.name).phoneFont(15).lineLimit(1)
                if let tag = parts.tag { Text(tag).phoneFont(10).tracking(1.2).opacity(0.8).lineLimit(1).layoutPriority(-1) }
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? StreamDesign.ink : .white)
            .padding(.horizontal, layout(11))
            .frame(height: max(44, layout(44)))
            .background { if selected { Capsule().fill(palette.cream) } }
        }
        .buttonStyle(PhonePressStyle())
        .id(id)
        .accessibilityIdentifier("group-" + id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The channels of the open category, in Live TV and in the player.
struct PhoneChannelList: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: LiveTVViewModel
    @ObservedObject var player: PhonePlayer
    let height: CGFloat
    let topSpace: CGFloat
    /// The rows are darker on a picture.
    var overPicture = false
    let select: (LiveChannel) -> Void

    var body: some View {
        if let notice = PhoneChannelNotice(viewModel) {
            notice
        } else {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: layout(7)) {
                        ForEach(viewModel.visibleChannels) { channel in
                            if !StreamNitStyle.isSeparator(channel.name) { row(channel) }
                        }
                        if viewModel.page.number + 1 < viewModel.page.pageCount {
                            ProgressView().tint(.white).padding(8).onAppear { viewModel.loadMore() }
                        }
                    }
                    .padding(.top, topSpace)
                    .padding(.bottom, layout(50))
                }
                .onAppear { if let id = player.channel?.id { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: player.fullscreen) { fullscreen in
                    if !fullscreen, let id = player.channel?.id { proxy.scrollTo(id) }
                }
                .id(viewModel.selectionID)
            }
        }
    }

    private func row(_ channel: LiveChannel) -> some View {
        Button { select(channel) } label: {
            PhoneChannelRow(channel: channel, favorite: viewModel.isFavorite(channel), playing: player.channel?.id == channel.id,
                            height: height, overPicture: overPicture, programmes: { await viewModel.programmes(for: $0) })
        }
        .buttonStyle(PhonePressStyle())
        .phoneFavoriteMenu(channel, viewModel)
        .id(channel.id)
        .accessibilityIdentifier("channel-" + channel.id)
        .accessibilityAddTraits(player.channel?.id == channel.id ? .isSelected : [])
    }
}

extension View {
    /// Holding a channel adds it to the favourites.
    func phoneFavoriteMenu(_ channel: LiveChannel, _ viewModel: LiveTVViewModel) -> some View {
        contextMenu {
            Button { viewModel.toggleFavorite(channel) } label: {
                Label(viewModel.isFavorite(channel) ? "Remove from favourites" : "Add to favourites",
                      systemImage: viewModel.isFavorite(channel) ? "heart.slash" : "heart")
            }
        }
    }
}

/// Why a list has no channels. Nil if it has some.
struct PhoneChannelNotice: View {
    private let text: String
    private let loading: Bool
    private let retry: (() -> Void)?

    @MainActor init?(_ viewModel: LiveTVViewModel) {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            (text, loading, retry) = ("Loading channels…", true, nil)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            (text, loading, retry) = (error, false, { Task { await viewModel.load() } })
        } else if viewModel.visibleChannels.isEmpty {
            let hidden = viewModel.categories.isEmpty && viewModel.page.totalCount == 0 && !viewModel.showingFavorites
            (text, loading, retry) = (hidden ? "All groups are hidden. You can show them in Settings, under Channel management."
                                             : "No channels in this list.", false, nil)
        } else { return nil }
    }

    var body: some View { PhoneNotice(text: text, loading: loading, retry: retry) }
}

/// Keeps the programmes of one channel up to date while its row is on the screen.
@MainActor
func followProgrammes(of channel: LiveChannel, load: (LiveChannel) async -> [EPGProgram]?, update: ([EPGProgram]?) -> Void) async {
    while !Task.isCancelled {
        let loaded = await load(channel)
        guard !Task.isCancelled else { return }
        update(loaded)
        let wait = loaded?.current()?.endDate?.timeIntervalSinceNow ?? 900
        do { try await Task.sleep(nanoseconds: UInt64(min(max(wait + 1, 30), 1_800) * 1_000_000_000)) } catch { return }
    }
}

/// Logo, name and what is on. The playing channel is cream.
private struct PhoneChannelRow: View {
    @Environment(\.streamPalette) private var palette
    @Environment(\.phoneLayout) private var layout
    let channel: LiveChannel
    let favorite: Bool
    let playing: Bool
    let height: CGFloat
    let overPicture: Bool
    let programmes: (LiveChannel) async -> [EPGProgram]?
    @State private var schedule: [EPGProgram] = []
    @State private var checked = false
    @State private var now = Date()

    var body: some View {
        let parts = StreamNitStyle.nameAndTag(channel.name)
        let shape = RoundedRectangle(cornerRadius: layout(21), style: .continuous)
        let current = schedule.current(at: now)
        HStack(spacing: layout(13)) {
            ChannelTile(name: parts.name, url: channel.logoURL, localData: channel.customLogoData,
                        width: layout(78), height: layout(height - 12), radius: layout(16), textSize: layout(15))
            VStack(alignment: .leading, spacing: layout(1)) {
                HStack(alignment: .firstTextBaseline, spacing: layout(8)) {
                    Text(parts.name).phoneFont(17).lineLimit(1)
                    if let tag = parts.tag { Text(tag).phoneFont(11).tracking(1.4).opacity(0.8).lineLimit(1).fixedSize() }
                }
                Text(current?.title ?? (checked ? "No programme information" : " ")).phoneFont(14, bold: false).lineLimit(1)
                    .foregroundStyle(playing ? (current == nil ? StreamDesign.mutedInk : StreamDesign.ink) : .white.opacity(0.78))
            }
            Spacer(minLength: 0)
            if favorite {
                Image(systemName: "heart.fill").font(.system(size: layout(15)))
                    .foregroundStyle(playing ? Color(red: 0.184, green: 0.435, blue: 0.816) : .white)
            }
        }
        .foregroundStyle(playing ? StreamDesign.ink : .white)
        .padding(.leading, layout(6)).padding(.trailing, layout(16))
        .frame(height: layout(height))
        .background {
            if playing { shape.fill(palette.cream) }
            else {
                if overPicture { shape.fill(palette.background.opacity(0.50)) }
                PhoneGloss(shape, strength: 0.75)
            }
        }
        .contentShape(shape)
        .task(id: channel.id) {
            await followProgrammes(of: channel, load: programmes) { loaded in
                if let loaded { schedule = loaded }
                checked = true
                now = Date()
            }
        }
    }
}
