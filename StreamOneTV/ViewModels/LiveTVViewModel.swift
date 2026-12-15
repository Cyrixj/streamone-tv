import Foundation
import Combine

@MainActor
final class LiveTVViewModel: ObservableObject {
    @Published private(set) var categories: [LiveCategory] = []
    @Published private(set) var channels: [LiveChannel] = []
    @Published private(set) var selectedChannel: LiveChannel?
    @Published private(set) var favoriteIDs: Set<String> = []
    @Published var selectedCategoryID: String?
    @Published var showingFavorites = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let service: any XtreamServicing

    init(service: any XtreamServicing) {
        self.service = service
    }

    var visibleChannels: [LiveChannel] {
        if showingFavorites {
            return channels.filter { favoriteIDs.contains($0.id) }
        }
        guard let selectedCategoryID else { return channels }
        return channels.filter { $0.categoryID == selectedCategoryID }
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            categories = try await service.fetchLiveCategories()
            channels = try await service.fetchLiveStreams(categoryID: nil)
            if selectedChannel == nil { selectedChannel = visibleChannels.first ?? channels.first }
        } catch let error as XtreamAPIError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = XtreamAPIError.connectionFailed.localizedDescription
        }
    }

    func selectAll() {
        selectedCategoryID = nil
        showingFavorites = false
        selectedChannel = visibleChannels.first
    }

    func selectFavorites() {
        selectedCategoryID = nil
        showingFavorites = true
        selectedChannel = visibleChannels.first
    }

    func selectCategory(_ category: LiveCategory) {
        selectedCategoryID = category.id
        showingFavorites = false
        selectedChannel = visibleChannels.first
    }

    func selectChannel(_ channel: LiveChannel) {
        selectedChannel = channel
    }

    func toggleFavorite(_ channel: LiveChannel) {
        if favoriteIDs.contains(channel.id) {
            favoriteIDs.remove(channel.id)
        } else {
            favoriteIDs.insert(channel.id)
        }
        if showingFavorites, selectedChannel?.id == channel.id, !favoriteIDs.contains(channel.id) {
            selectedChannel = visibleChannels.first
        }
    }

    func isFavorite(_ channel: LiveChannel) -> Bool {
        favoriteIDs.contains(channel.id)
    }
}
