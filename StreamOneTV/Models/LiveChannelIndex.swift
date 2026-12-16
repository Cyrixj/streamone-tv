import Foundation

/// A value-type index over a provider's channel list. It is built once after decoding,
/// so category changes and focus-driven SwiftUI updates do not repeatedly scan all rows.
struct LiveChannelIndex: Sendable {
    private let channels: [LiveChannel]
    private let allPositions: [Int]
    private let positionsByCategory: [String: [Int]]
    private let positionByID: [String: Int]
    private let normalizedNames: [String]
    private let positionsByGram: [String: [Int]]

    init(channels: [LiveChannel]) {
        self.channels = channels
        allPositions = Array(channels.indices)

        var categoryPositions: [String: [Int]] = [:]
        var idPositions: [String: Int] = [:]
        var names: [String] = []
        var gramPositions: [String: [Int]] = [:]
        categoryPositions.reserveCapacity(128)
        idPositions.reserveCapacity(channels.count)
        names.reserveCapacity(channels.count)

        for (position, channel) in channels.enumerated() {
            if let categoryID = channel.categoryID {
                categoryPositions[categoryID, default: []].append(position)
            }
            idPositions[channel.id] = position

            let name = Self.normalize(channel.name)
            names.append(name)
            var seenGrams = Set<String>()
            let characters = Array(name)
            guard characters.count >= 3 else { continue }
            for start in 0...(characters.count - 3) {
                let gram = String(characters[start..<(start + 3)])
                if seenGrams.insert(gram).inserted {
                    gramPositions[gram, default: []].append(position)
                }
            }
        }

        positionsByCategory = categoryPositions
        positionByID = idPositions
        normalizedNames = names
        positionsByGram = gramPositions
    }

    var count: Int { channels.count }

    func matching(categoryID: String?, favoriteIDs: Set<String>?, query: String = "") -> [LiveChannel] {
        let normalizedQuery = Self.normalize(query).trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryPositions = categoryID.map { positionsByCategory[$0] ?? [] } ?? allPositions

        var favoritePositions: [Int]?
        if let favoriteIDs {
            favoritePositions = favoriteIDs.compactMap { positionByID[$0] }.sorted()
        }

        let queryPositions = normalizedQuery.isEmpty ? nil : positions(matching: normalizedQuery)
        let candidates = [categoryPositions, favoritePositions, queryPositions]
            .compactMap { $0 }
            .min(by: { $0.count < $1.count }) ?? categoryPositions

        return candidates.compactMap { position in
            guard position < channels.count else { return nil }
            if let categoryID, channels[position].categoryID != categoryID { return nil }
            if let favoriteIDs, !favoriteIDs.contains(channels[position].id) { return nil }
            if !normalizedQuery.isEmpty, !normalizedNames[position].contains(normalizedQuery) { return nil }
            return channels[position]
        }
    }

    private func positions(matching query: String) -> [Int] {
        let characters = Array(query)
        guard characters.count >= 3 else {
            // Short queries are uncommon after the view-model debounce. They use a
            // bounded scan rather than maintaining a much larger one- and two-gram index.
            return Array(channels.indices)
        }

        var queryGrams = Set<String>()
        for start in 0...(characters.count - 3) {
            queryGrams.insert(String(characters[start..<(start + 3)]))
        }
        let lists = queryGrams.compactMap { positionsByGram[$0] }.sorted { $0.count < $1.count }
        guard let first = lists.first else { return [] }
        guard lists.count > 1 else { return first }

        var intersection = Set(first)
        for list in lists.dropFirst() {
            intersection.formIntersection(list)
            if intersection.isEmpty { return [] }
        }
        return intersection.sorted()
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
