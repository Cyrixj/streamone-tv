import Foundation

/// Stores category positions once and keeps display pages small. Search runs off the main actor.
struct LiveChannelIndex: Sendable {
    private let channels: [LiveChannel]
    private let allPositions: [Int]
    private let positionsByCategory: [String: [Int]]
    private let positionByID: [String: Int]
    private let normalizedNames: [String]

    init(channels: [LiveChannel]) {
        self.channels = channels
        var all: [Int] = []
        var categories: [String: [Int]] = [:]
        var ids: [String: Int] = [:]
        var names: [String] = []
        all.reserveCapacity(channels.count)
        ids.reserveCapacity(channels.count)
        names.reserveCapacity(channels.count)
        for (position, channel) in channels.enumerated() {
            names.append(Self.normalize(channel.name))
            guard ids[channel.id] == nil else { continue }
            ids[channel.id] = position
            all.append(position)
            if let category = channel.categoryID {
                categories[category, default: []].append(position)
            }
        }
        allPositions = all
        positionsByCategory = categories
        positionByID = ids
        normalizedNames = names
    }

    var count: Int { allPositions.count }

    func channel(at position: Int) -> LiveChannel? {
        channels.indices.contains(position) ? channels[position] : nil
    }

    func position(forID id: String) -> Int? { positionByID[id] }

    func matchingPositions(categoryID: String?, favoriteIDs: Set<String>?, query: String = "") -> [Int] {
        let category = categoryID.map { positionsByCategory[$0] ?? [] } ?? allPositions
        let favorites = favoriteIDs.map { $0.compactMap { positionByID[$0] }.sorted() }
        let candidates = favorites.map { $0.count < category.count ? $0 : category } ?? category
        let needle = Self.normalize(query).trimmingCharacters(in: .whitespacesAndNewlines)
        if favoriteIDs == nil && needle.isEmpty { return category }

        var matches: [Int] = []
        for (offset, position) in candidates.enumerated() {
            if offset.isMultiple(of: 1024), Task.isCancelled { return [] }
            let channel = channels[position]
            if let categoryID, channel.categoryID != categoryID { continue }
            if let favoriteIDs, !favoriteIDs.contains(channel.id) { continue }
            if !needle.isEmpty, !normalizedNames[position].contains(needle) { continue }
            matches.append(position)
        }
        return matches
    }

    func matching(categoryID: String?, favoriteIDs: Set<String>?, query: String = "") -> [LiveChannel] {
        matchingPositions(categoryID: categoryID, favoriteIDs: favoriteIDs, query: query).compactMap(channel(at:))
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

struct LibraryPage: Sendable {
    static let size = 150
    private(set) var positions: [Int] = []
    private(set) var number = 0

    var totalCount: Int { positions.count }
    var pageCount: Int { max(1, (totalCount + Self.size - 1) / Self.size) }
    var currentPositions: ArraySlice<Int> {
        let start = min(number * Self.size, totalCount)
        return positions[start..<min(start + Self.size, totalCount)]
    }

    mutating func reset(_ positions: [Int]) {
        self.positions = positions
        number = 0
    }

    @discardableResult
    mutating func move(to number: Int) -> Bool {
        guard (0..<pageCount).contains(number), self.number != number else { return false }
        self.number = number
        return true
    }

    mutating func reveal(position: Int) {
        guard let offset = positions.firstIndex(of: position) else { return }
        number = offset / Self.size
    }
}
