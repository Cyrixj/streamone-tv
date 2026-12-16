import SwiftUI

struct LiveTVView: View {
    @StateObject private var viewModel: LiveTVViewModel
    let account: XtreamAccount
    let onDisconnect: () -> Void

    @State private var showingDisconnectConfirmation = false
    @FocusState private var focusedCategory: String?

    init(service: any XtreamServicing, account: XtreamAccount, onDisconnect: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: LiveTVViewModel(service: service))
        self.account = account
        self.onDisconnect = onDisconnect
    }

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 22)]

    var body: some View {
        VStack(spacing: 22) {
            header
            HStack(alignment: .top, spacing: 32) {
                categoryNavigation
                    .frame(width: 290)
                channelContent
            }
            selectedChannelPanel
                .frame(height: 145)
        }
        .padding(.horizontal, 64)
        .padding(.vertical, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.gradient)
        .onAppear { focusedCategory = "__all__" }
        .task { await viewModel.load() }
        .confirmationDialog("Disconnect provider?", isPresented: $showingDisconnectConfirmation, titleVisibility: .visible) {
            Button("Disconnect and Remove Saved Login", role: .destructive, action: onDisconnect)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes the saved provider credentials from Keychain.")
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Live TV").font(.largeTitle.weight(.bold))
                if let expirationDate = account.expirationDate {
                    Text("Account expires \(expirationDate.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Disconnect") { showingDisconnectConfirmation = true }
                .accessibilityIdentifier("disconnectButton")
        }
    }

    private var categoryNavigation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browse").font(.headline).foregroundStyle(.secondary).padding(.leading, 14)
            ScrollView {
                VStack(spacing: 8) {
                    categoryButton("All Channels", id: "__all__", selected: !viewModel.showingFavorites && viewModel.selectedCategoryID == nil) {
                        viewModel.selectAll()
                    }
                    categoryButton("Favourites", id: "__favorites__", selected: viewModel.showingFavorites) {
                        viewModel.selectFavorites()
                    }
                    ForEach(viewModel.categories) { category in
                        categoryButton(category.name, id: category.id, selected: viewModel.selectedCategoryID == category.id && !viewModel.showingFavorites) {
                            viewModel.selectCategory(category)
                        }
                    }
                }
            }
        }
    }

    private func categoryButton(_ title: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                if selected { Image(systemName: "chevron.right") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(selected ? Color.blue.opacity(0.28) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .focused($focusedCategory, equals: id)
        .accessibilityIdentifier("category-\(id)")
    }

    @ViewBuilder
    private var channelContent: some View {
        if viewModel.isLoading && viewModel.channels.isEmpty {
            VStack(spacing: 14) { ProgressView(); Text("Loading live channels…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.channels.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.orange)
                Text(error).font(.title3).multilineTextAlignment(.center)
                Button("Retry") { Task { await viewModel.load() } }
                    .accessibilityIdentifier("retryLiveTVButton")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.visibleChannels.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "antenna.radiowaves.left.and.right").font(.largeTitle).foregroundStyle(.secondary)
                Text("No Channels").font(.title2.weight(.semibold))
                Text(viewModel.showingFavorites ? "Mark a channel as a favourite to find it here." : "This category does not contain any channels.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(viewModel.visibleChannels) { channel in
                        channelCard(channel)
                    }
                }
                .padding(8)
            }
            .accessibilityIdentifier("liveChannelGrid")
        }
    }

    private func channelCard(_ channel: LiveChannel) -> some View {
        Button { viewModel.selectChannel(channel) } label: {
            HStack(spacing: 16) {
                AsyncImage(url: channel.logoURL) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() }
                    else { Image(systemName: "tv").resizable().scaledToFit().padding(22).foregroundStyle(.secondary) }
                }
                .frame(width: 74, height: 74)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 6) {
                    Text(channel.name).font(.headline).lineLimit(2)
                    if let number = channel.channelNumber { Text("Channel \(number)").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if viewModel.isFavorite(channel) { Image(systemName: "star.fill").foregroundStyle(.yellow) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 106, alignment: .leading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("channel-\(channel.id)")
    }

    private var selectedChannelPanel: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 7) {
                Text("SELECTED CHANNEL").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                Text(viewModel.selectedChannel?.name ?? "Choose a channel")
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("selectedChannelName")
                Text("Live channel details").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let channel = viewModel.selectedChannel {
                Button {
                    viewModel.toggleFavorite(channel)
                } label: {
                    Label(viewModel.isFavorite(channel) ? "Remove Favourite" : "Add Favourite", systemImage: viewModel.isFavorite(channel) ? "star.slash" : "star")
                }
                .accessibilityIdentifier("favoriteChannelButton")
            }
            if let error = viewModel.errorMessage, !viewModel.channels.isEmpty {
                Button("Retry") { Task { await viewModel.load() } }
                    .accessibilityLabel("Retry loading live TV: \(error)")
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }
}
