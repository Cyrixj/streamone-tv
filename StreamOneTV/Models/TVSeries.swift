import Foundation

struct TVSeries: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    let posterURL: URL?
    var categoryID: String?
    let plot: String?
    let addedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id, seriesID = "series_id", name, title, cover, coverURL = "cover_url", categoryID = "category_id", plot, overview, added, lastModified = "last_modified"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = flexibleString(container, forKey: .seriesID) ?? flexibleString(container, forKey: .id) else {
            throw DecodingError.dataCorruptedError(forKey: .seriesID, in: container, debugDescription: "Missing series identifier")
        }
        self.id = id
        self.name = [flexibleString(container, forKey: .name), flexibleString(container, forKey: .title)]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .first ?? "Series \(id)"
        posterURL = validMediaURL(
            flexibleString(container, forKey: .cover)
                ?? flexibleString(container, forKey: .coverURL)
        )
        categoryID = flexibleString(container, forKey: .categoryID)
        plot = flexibleString(container, forKey: .plot) ?? flexibleString(container, forKey: .overview)
        addedAt = providerAddedDate(flexibleString(container, forKey: .added) ?? flexibleString(container, forKey: .lastModified))
    }
}

struct SeriesEpisode: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let seasonNumber: String?
    let episodeNumber: String?
    let containerExtension: String
    let streamURL: URL?
    let plot: String?
    let duration: String?
    let artworkURL: URL?

    private enum CodingKeys: String, CodingKey {
        case episodeID = "id", streamID = "stream_id", title, name, episodeName = "episode_name"
        case season = "season", seasonNumber = "season_number", episodeNum = "episode_num", episode
        case containerExtension = "container_extension", fileExtension = "extension"
        case streamURL = "stream_url", directSource = "direct_source", plot, info, duration
        case movieImage = "movie_image", cover
    }

    private enum InfoKeys: String, CodingKey { case movieImage = "movie_image", cover, plot, duration }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = flexibleString(container, forKey: .episodeID)
                ?? flexibleString(container, forKey: .streamID) else {
            throw DecodingError.dataCorruptedError(forKey: .episodeID, in: container, debugDescription: "Missing episode identifier")
        }
        self.id = id
        title = [flexibleString(container, forKey: .title), flexibleString(container, forKey: .episodeName), flexibleString(container, forKey: .name)]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .first ?? "Episode \(flexibleString(container, forKey: .episodeNum) ?? "")"
        seasonNumber = flexibleString(container, forKey: .seasonNumber) ?? flexibleString(container, forKey: .season)
        episodeNumber = flexibleString(container, forKey: .episodeNum) ?? flexibleString(container, forKey: .episode)
        let rawExtension = flexibleString(container, forKey: .containerExtension) ?? flexibleString(container, forKey: .fileExtension) ?? "mp4"
        containerExtension = !rawExtension.isEmpty && rawExtension.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").inverted) == nil ? rawExtension : "mp4"
        streamURL = [CodingKeys.streamURL, .directSource].compactMap {
            validMediaURL(flexibleString(container, forKey: $0))
        }.first
        let info = try? container.nestedContainer(keyedBy: InfoKeys.self, forKey: .info)
        plot = flexibleString(container, forKey: .plot) ?? info.flatMap { flexibleString($0, forKey: .plot) }
        duration = flexibleString(container, forKey: .duration) ?? info.flatMap { flexibleString($0, forKey: .duration) }
        artworkURL = validMediaURL(flexibleString(container, forKey: .movieImage)
            ?? flexibleString(container, forKey: .cover)
            ?? info.flatMap { flexibleString($0, forKey: .movieImage) ?? flexibleString($0, forKey: .cover) })
    }
}

struct SeriesSeason: Identifiable, Hashable, Sendable {
    let number: String
    let name: String
    let episodes: [SeriesEpisode]

    var id: String { number }
}

struct SeriesDetails: Hashable, Sendable {
    let name: String?
    let plot: String?
    let posterURL: URL?
    let seasons: [SeriesSeason]
    var backdropURL: URL? = nil
    var genre: String? = nil
    var releaseDate: String? = nil
    var rating: String? = nil
}

enum XtreamSeriesInfoParser {
    static func parse(_ data: Data) throws -> SeriesDetails {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw XtreamAPIError.invalidResponse
        }
        let info = root["info"] as? [String: Any] ?? root
        let rawEpisodeRoot = root["episodes"] ?? info["episodes"]
        var episodesBySeason: [String: [Any]] = [:]
        if let seasons = rawEpisodeRoot as? [String: Any] {
            for (seasonNumber, value) in seasons {
                if let array = value as? [Any] {
                    episodesBySeason[seasonNumber] = array
                } else if let episodeMap = value as? [String: Any] {
                    episodesBySeason[seasonNumber] = Array(episodeMap.values)
                }
            }
        } else if let episodeArray = rawEpisodeRoot as? [Any] {
            for episode in episodeArray {
                guard let object = episode as? [String: Any],
                      let seasonNumber = stringValue(object["season"] ?? object["season_number"]) else { continue }
                episodesBySeason[seasonNumber, default: []].append(episode)
            }
        }
        let seasonMetadata = (root["seasons"] as? [[String: Any]] ?? []).reduce(into: [String: [String: Any]]()) { result, season in
            guard let number = stringValue(season["season_number"] ?? season["season"] ?? season["id"]) else { return }
            result[number] = season
        }

        let decoder = JSONDecoder()
        let seasons = episodesBySeason.keys.sorted(by: numericAwareLess).map { number -> SeriesSeason in
            let rawEpisodes = episodesBySeason[number] ?? []
            let episodes = rawEpisodes.compactMap { raw -> SeriesEpisode? in
                guard JSONSerialization.isValidJSONObject(raw),
                      let itemData = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
                return try? decoder.decode(SeriesEpisode.self, from: itemData)
            }.sorted { numericAwareLess($0.episodeNumber ?? $0.id, $1.episodeNumber ?? $1.id) }
            let metadata = seasonMetadata[number]
            let name = stringValue(metadata?["name"]) ?? "Season \(number)"
            return SeriesSeason(number: number, name: name, episodes: episodes)
        }

        // Some lists begin with an empty entry.
        let backdrops = info["backdrop_path"] as? [Any] ?? [info["backdrop_path"] as Any]
        return SeriesDetails(
            name: stringValue(info["name"] ?? info["title"]),
            plot: stringValue(info["plot"] ?? info["description"]),
            posterURL: validMediaURL(stringValue(info["cover"] ?? info["movie_image"])),
            seasons: seasons,
            backdropURL: backdrops.lazy.compactMap { validMediaURL(stringValue($0)) }.first,
            genre: stringValue(info["genre"]),
            releaseDate: stringValue(info["releaseDate"] ?? info["release_date"] ?? info["releasedate"]),
            rating: stringValue(info["rating"])
        )
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func numericAwareLess(_ left: String, _ right: String) -> Bool {
        if let leftNumber = Int(left), let rightNumber = Int(right), leftNumber != rightNumber { return leftNumber < rightNumber }
        return left.localizedStandardCompare(right) == .orderedAscending
    }
}

private func validMediaURL(_ raw: String?) -> URL? {
    guard let raw, let url = URL(string: raw),
          let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
    return url
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
