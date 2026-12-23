import Foundation

struct VODMovie: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    let posterURL: URL?
    var categoryID: String?
    let containerExtension: String
    let streamURL: URL?
    let plot: String?
    let director: String?
    let cast: String?
    let genre: String?
    let runtime: String?
    let releaseDate: String?
    let rating: String?
    let addedAt: Date?
    let backdropURL: URL?

    private enum CodingKeys: String, CodingKey {
        case id, streamID = "stream_id", movieID = "movie_id", name, title
        case streamIcon = "stream_icon", cover, movieImage = "movie_image", backdropPath = "backdrop_path"
        case categoryID = "category_id", containerExtension = "container_extension", fileExtension = "extension"
        case streamURL = "stream_url", directSource = "direct_source", url
        case plot, description, director, cast, genre, duration, durationSecs = "duration_secs", added
        case releaseDate = "releasedate", alternateReleaseDate = "release_date", year, rating
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = flexibleString(container, forKey: .streamID)
                ?? flexibleString(container, forKey: .movieID)
                ?? flexibleString(container, forKey: .id) else {
            throw DecodingError.dataCorruptedError(forKey: .streamID, in: container, debugDescription: "Missing VOD stream identifier")
        }
        self.id = id
        self.name = [flexibleString(container, forKey: .name), flexibleString(container, forKey: .title)]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            .first ?? "Movie \(id)"
        posterURL = validMediaURL(
            flexibleString(container, forKey: .streamIcon)
                ?? flexibleString(container, forKey: .cover)
                ?? flexibleString(container, forKey: .movieImage)
        )
        categoryID = flexibleString(container, forKey: .categoryID)
        let rawExtension = flexibleString(container, forKey: .containerExtension)
            ?? flexibleString(container, forKey: .fileExtension)
            ?? "mp4"
        containerExtension = !rawExtension.isEmpty && rawExtension.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").inverted) == nil ? rawExtension : "mp4"
        streamURL = [CodingKeys.streamURL, .directSource, .url].compactMap {
            validMediaURL(flexibleString(container, forKey: $0))
        }.first
        plot = flexibleString(container, forKey: .plot) ?? flexibleString(container, forKey: .description)
        director = flexibleString(container, forKey: .director)
        cast = flexibleString(container, forKey: .cast)
        genre = flexibleString(container, forKey: .genre)
        runtime = flexibleString(container, forKey: .durationSecs) ?? flexibleString(container, forKey: .duration)
        releaseDate = flexibleString(container, forKey: .releaseDate)
            ?? flexibleString(container, forKey: .alternateReleaseDate)
            ?? flexibleString(container, forKey: .year)
        rating = flexibleString(container, forKey: .rating)
        addedAt = providerAddedDate(flexibleString(container, forKey: .added))
        // Some lists begin with an empty entry.
        let backdrops = try? container.decode([String?].self, forKey: .backdropPath)
        backdropURL = backdrops?.lazy.compactMap(validMediaURL).first ?? validMediaURL(flexibleString(container, forKey: .backdropPath))
    }

    var runtimeDisplay: String? {
        guard let runtime, !runtime.isEmpty else { return nil }
        guard let seconds = Int(runtime), seconds > 0 else { return runtime }
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }
}

enum XtreamVODInfoParser {
    static func parse(_ data: Data) throws -> VODMovie {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw XtreamAPIError.invalidResponse
        }
        var movie = root["movie_data"] as? [String: Any] ?? [:]
        if let info = root["info"] as? [String: Any] {
            for (key, value) in info where isEmpty(movie[key]) { movie[key] = value }
        }
        guard !movie.isEmpty,
              JSONSerialization.isValidJSONObject(movie),
              let movieData = try? JSONSerialization.data(withJSONObject: movie) else {
            throw XtreamAPIError.invalidResponse
        }
        do {
            return try JSONDecoder().decode(VODMovie.self, from: movieData)
        } catch {
            throw XtreamAPIError.invalidResponse
        }
    }

    /// An empty value in one half of the answer must not hide the real one in the other half.
    private static func isEmpty(_ value: Any?) -> Bool {
        switch value {
        case nil, is NSNull: return true
        case let text as String: return text.isEmpty
        case let list as [Any]: return list.isEmpty
        default: return false
        }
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
