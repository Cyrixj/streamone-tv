import SwiftUI

struct PhoneLiveView: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: LiveTVViewModel
    @ObservedObject var player: PhonePlayer

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: layout(8)) {
                Text("Live TV").phoneFont(24).padding(.leading, layout(13)).frame(height: layout(36))
                PhoneCategoryList(viewModel: viewModel, bottomSpace: player.engine == nil ? layout(20) : layout(84))
            }
            .padding(.top, layout(14))
            .frame(width: layout(210))
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.3), .white.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(width: 1).padding(.vertical, layout(28)).padding(.horizontal, layout(15))
            PhoneChannelList(viewModel: viewModel, player: player, height: 62, topSpace: layout(14)) { player.play($0) }
                .padding(.trailing, layout.contentTrailing)
                .overlay(alignment: .bottom) { PhoneBottomFade() }
        }
        .accessibilityIdentifier("phoneLive")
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

private struct PhoneCategoryList: View {
    @Environment(\.phoneLayout) private var layout
    @ObservedObject var viewModel: LiveTVViewModel
    let bottomSpace: CGFloat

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
                .padding(.bottom, bottomSpace)
            }
            .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
            .onChange(of: viewModel.categories.count) { _ in proxy.scrollTo(selectedID, anchor: .center) }
        }
    }

    private func row(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        let parts = StreamNitStyle.nameAndTag(title, isCategory: true)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCode = StreamNitStyle.displayName(title) != trimmed
        let selected = selectedID == id
        return Button(action: action) {
            HStack(spacing: layout(10)) {
                Group {
                    if hasCode { Text(String(trimmed.prefix(2))).phoneFont(11).frame(width: layout(24), height: layout(18))
                        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: layout(5))) }
                    else { Image(systemName: icon).font(.system(size: layout(15), weight: .semibold)) }
                }
                .frame(width: layout(24))
                Text(parts.name).phoneFont(15).lineLimit(1)
                if let tag = parts.tag { Text(tag).phoneFont(10).tracking(1.2).opacity(0.8).lineLimit(1).layoutPriority(-1) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, layout(11))
            .frame(height: max(44, layout(44)))
            .background {
                if selected {
                    Capsule().fill(.white.opacity(0.20)).overlay { Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1) }
                }
            }
        }
        .buttonStyle(PhonePressStyle())
        .id(id)
        .accessibilityIdentifier("category-" + id)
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
    let select: (LiveChannel) -> Void

    var body: some View {
        if viewModel.isLoading && viewModel.page.totalCount == 0 {
            PhoneNotice(text: "Loading channels…", loading: true)
        } else if let error = viewModel.errorMessage, viewModel.page.totalCount == 0 {
            PhoneNotice(text: error) { Task { await viewModel.load() } }
        } else if viewModel.visibleChannels.isEmpty {
            PhoneNotice(text: viewModel.categories.isEmpty && viewModel.page.totalCount == 0 && !viewModel.showingFavorites
                ? "All groups are hidden. You can show them in Settings, under Channel management." : "No channels in this list.")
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
                            height: height, programmes: { await viewModel.programmes(for: $0) })
        }
        .buttonStyle(PhonePressStyle())
        .contextMenu {
            Button { viewModel.toggleFavorite(channel) } label: {
                Label(viewModel.isFavorite(channel) ? "Remove from favourites" : "Add to favourites",
                      systemImage: viewModel.isFavorite(channel) ? "heart.slash" : "heart")
            }
        }
        .id(channel.id)
        .accessibilityIdentifier("channel-" + channel.id)
        .accessibilityAddTraits(player.channel?.id == channel.id ? .isSelected : [])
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
                        width: layout(82), height: layout(height - 12), radius: layout(16), textSize: layout(16))
            VStack(alignment: .leading, spacing: layout(1)) {
                HStack(alignment: .firstTextBaseline, spacing: layout(8)) {
                    Text(parts.name).phoneFont(17).lineLimit(1)
                    if let tag = parts.tag { Text(tag).phoneFont(11).tracking(1.4).opacity(0.8).lineLimit(1).fixedSize() }
                }
                Text(current?.title ?? (checked ? "No programme information" : " ")).phoneFont(14, bold: false).lineLimit(1)
                    .foregroundStyle(playing ? (current == nil ? StreamDesign.mutedInk : StreamDesign.ink) : .white.opacity(0.74))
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
        .background { shape.fill(playing ? palette.cream : .white.opacity(0.09)) }
        .contentShape(shape)
        .task(id: channel.id) { await follow() }
    }

    private func follow() async {
        while !Task.isCancelled {
            let loaded = await programmes(channel)
            guard !Task.isCancelled else { return }
            if let loaded { schedule = loaded }
            checked = true
            now = Date()
            let wait = schedule.current(at: now)?.endDate?.timeIntervalSince(now) ?? 900
            do { try await Task.sleep(nanoseconds: UInt64(min(max(wait + 1, 30), 1_800) * 1_000_000_000)) } catch { return }
        }
    }
}
