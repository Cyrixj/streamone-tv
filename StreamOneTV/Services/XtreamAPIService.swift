import Foundation
import CryptoKit

protocol XtreamServicing {
    var accountScope: String { get }
    /// Connects StreamNit on the iPhone with StreamNit on the Apple TV. Nil if there is no login.
    func handoffKey() async -> Data?
    func isSensitivePlaylistLabel(_ value: String) -> Bool
    func allowsPlaylistEPG(for channel: LiveChannel) async -> Bool
    func authenticate() async throws -> XtreamAccount
    func fetchLiveCategories() async throws -> [LiveCategory]
    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel]
    func fetchVODCategories() async throws -> [LiveCategory]
    func fetchVODMovies(categoryID: String?) async throws -> [VODMovie]
    func fetchVODDetails(movieID: String) async throws -> VODMovie
    func fetchSeriesCategories() async throws -> [LiveCategory]
    func fetchSeries(categoryID: String?) async throws -> [TVSeries]
    func fetchSeriesDetails(seriesID: String) async throws -> SeriesDetails
    func fetchShortEPG(streamID: String, limit: Int) async throws -> [EPGProgram]
    func liveStreamURL(for channel: LiveChannel) throws -> URL?
    func vodStreamURL(for movie: VODMovie) throws -> URL?
    func episodeStreamURL(for episode: SeriesEpisode) throws -> URL?
    func livePlaybackSource(for channel: LiveChannel) throws -> PlaybackSource?
    func vodPlaybackSource(for movie: VODMovie) throws -> PlaybackSource?
    func episodePlaybackSource(for episode: SeriesEpisode) throws -> PlaybackSource?
}

private enum XtreamCachedValue: Sendable {
    case liveCategories([LiveCategory])
    case liveStreams([LiveChannel])
    case vodCategories([LiveCategory])
    case vodMovies([VODMovie])
    case vodDetails(VODMovie)
    case seriesCategories([LiveCategory])
    case series([TVSeries])
    case seriesDetails(SeriesDetails)
    case epg([EPGProgram])
}

private actor XtreamCatalogueCache {
    private struct Entry: Sendable {
        let value: XtreamCachedValue
        let expiresAt: Date
    }

    private var entries: [String: Entry] = [:]

    func value(for key: String) -> XtreamCachedValue? {
        guard let entry = entries[key] else { return nil }
        guard entry.expiresAt > Date() else {
            entries[key] = nil
            return nil
        }
        return entry.value
    }

    func store(_ value: XtreamCachedValue, for key: String, lifetime: TimeInterval = 300) {
        if entries[key] == nil, entries.count >= 64,
           let oldestKey = entries.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            entries[oldestKey] = nil
        }
        entries[key] = Entry(value: value, expiresAt: Date().addingTimeInterval(lifetime))
    }
}

extension XtreamServicing {
    var accountScope: String { "default" }
    func handoffKey() async -> Data? { nil }
    func allowsPlaylistEPG(for channel: LiveChannel) async -> Bool { true }
    func isSensitivePlaylistLabel(_ value: String) -> Bool {
        value.contains("://") || value.range(of: #"(?i)(username|password|token)="#, options: .regularExpression) != nil
    }
    func liveStreamURL(for channel: LiveChannel) throws -> URL? { channel.streamURL }
    func fetchVODCategories() async throws -> [LiveCategory] { [] }
    func fetchVODMovies(categoryID: String?) async throws -> [VODMovie] { [] }
    func fetchVODDetails(movieID: String) async throws -> VODMovie { throw XtreamAPIError.invalidResponse }
    func fetchSeriesCategories() async throws -> [LiveCategory] { [] }
    func fetchSeries(categoryID: String?) async throws -> [TVSeries] { [] }
    func fetchSeriesDetails(seriesID: String) async throws -> SeriesDetails {
        SeriesDetails(name: nil, plot: nil, posterURL: nil, seasons: [])
    }
    func fetchShortEPG(streamID: String, limit: Int) async throws -> [EPGProgram] { [] }
    func vodStreamURL(for movie: VODMovie) throws -> URL? { movie.streamURL }
    func episodeStreamURL(for episode: SeriesEpisode) throws -> URL? { episode.streamURL }
    func livePlaybackSource(for channel: LiveChannel) throws -> PlaybackSource? {
        try liveStreamURL(for: channel).map { PlaybackSource(url: $0) }
    }
    func vodPlaybackSource(for movie: VODMovie) throws -> PlaybackSource? {
        try vodStreamURL(for: movie).map { PlaybackSource(url: $0) }
    }
    func episodePlaybackSource(for episode: SeriesEpisode) throws -> PlaybackSource? {
        try episodeStreamURL(for: episode).map { PlaybackSource(url: $0) }
    }
}

struct XtreamAPIService: XtreamServicing {
    private static let providerSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    let server: XtreamServerURL
    private let credentials: ProviderCredentials
    private let session: URLSession
    private let catalogueCache: XtreamCatalogueCache
    private let allowedOutputFormats: [String]
    private let serverTimeZone: TimeZone?

    func handoffKey() async -> Data? { await TVHandoff.key(username: credentials.username, password: credentials.password) }

    var accountScope: String {
        let identity = "\(server.baseURL.absoluteString)\n\(credentials.username)"
        let digest = SHA256.hash(data: Data(identity.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func isSensitivePlaylistLabel(_ value: String) -> Bool {
        let secrets = [credentials.username, credentials.password].filter { !$0.isEmpty }
        return value.contains("://") ||
            value.range(of: #"(?i)(username|password|token)="#, options: .regularExpression) != nil ||
            secrets.contains { secret in
                value.range(of: secret, options: .caseInsensitive) != nil ||
                    secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).map {
                        value.range(of: $0, options: .caseInsensitive) != nil
                    } == true
            }
    }

    init(serverURL: String, credentials: ProviderCredentials, session: URLSession? = nil) throws {
        self.server = try XtreamServerURL(serverURL)
        self.credentials = credentials
        self.session = session ?? Self.providerSession
        catalogueCache = XtreamCatalogueCache()
        allowedOutputFormats = []
        serverTimeZone = nil
    }

    private init(server: XtreamServerURL, credentials: ProviderCredentials, session: URLSession,
                 catalogueCache: XtreamCatalogueCache, account: XtreamAccount) {
        self.server = server
        self.credentials = credentials
        self.session = session
        self.catalogueCache = catalogueCache
        allowedOutputFormats = account.allowedOutputFormats
        serverTimeZone = account.serverInfo?.timeZone.flatMap(TimeZone.init(identifier:))
    }

    func configured(for account: XtreamAccount) -> XtreamAPIService {
        XtreamAPIService(server: server, credentials: credentials, session: session,
                         catalogueCache: catalogueCache, account: account)
    }

    func authenticate() async throws -> XtreamAccount {
        let data = try await request(action: nil)
        return try XtreamAuthenticationParser.parse(data)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        if case .liveCategories(let cached)? = await catalogueCache.value(for: "liveCategories") { return cached }
        let data = try await request(action: "get_live_categories")
        let categories = try await decodeList(LiveCategory.self, from: data, wrapperKeys: ["categories", "data"])
        await catalogueCache.store(.liveCategories(categories), for: "liveCategories")
        return categories
    }

    func fetchLiveStreams(categoryID: String? = nil) async throws -> [LiveChannel] {
        let data = try await request(action: "get_live_streams", categoryID: categoryID)
        let channels = try await decodeList(LiveChannel.self, from: data, wrapperKeys: ["streams", "channels", "data"])
        return channels
    }

    func fetchVODCategories() async throws -> [LiveCategory] {
        if case .vodCategories(let cached)? = await catalogueCache.value(for: "vodCategories") { return cached }
        let data = try await request(action: "get_vod_categories")
        let categories = try await decodeList(LiveCategory.self, from: data, wrapperKeys: ["categories", "data"])
        await catalogueCache.store(.vodCategories(categories), for: "vodCategories")
        return categories
    }

    func fetchVODMovies(categoryID: String? = nil) async throws -> [VODMovie] {
        let data = try await request(action: "get_vod_streams", categoryID: categoryID)
        let movies = try await decodeList(VODMovie.self, from: data, wrapperKeys: ["streams", "movies", "data"])
        return movies
    }

    func fetchVODDetails(movieID: String) async throws -> VODMovie {
        let cacheKey = "vodDetails:\(movieID)"
        if case .vodDetails(let cached)? = await catalogueCache.value(for: cacheKey) { return cached }
        let data = try await request(action: "get_vod_info", extraQuery: ["vod_id": movieID])
        let movie = try XtreamVODInfoParser.parse(data)
        await catalogueCache.store(.vodDetails(movie), for: cacheKey)
        return movie
    }

    func fetchSeriesCategories() async throws -> [LiveCategory] {
        if case .seriesCategories(let cached)? = await catalogueCache.value(for: "seriesCategories") { return cached }
        let data = try await request(action: "get_series_categories")
        let categories = try await decodeList(LiveCategory.self, from: data, wrapperKeys: ["categories", "data"])
        await catalogueCache.store(.seriesCategories(categories), for: "seriesCategories")
        return categories
    }

    func fetchSeries(categoryID: String? = nil) async throws -> [TVSeries] {
        let data = try await request(action: "get_series", categoryID: categoryID)
        let series = try await decodeList(TVSeries.self, from: data, wrapperKeys: ["series", "streams", "data"])
        return series
    }

    func fetchSeriesDetails(seriesID: String) async throws -> SeriesDetails {
        let cacheKey = "seriesDetails:\(seriesID)"
        if case .seriesDetails(let cached)? = await catalogueCache.value(for: cacheKey) { return cached }
        let data = try await request(action: "get_series_info", extraQuery: ["series_id": seriesID])
        let details = try XtreamSeriesInfoParser.parse(data)
        await catalogueCache.store(.seriesDetails(details), for: cacheKey)
        return details
    }

    func fetchShortEPG(streamID: String, limit: Int = 2) async throws -> [EPGProgram] {
        let boundedLimit = max(1, min(limit, 10))
        let cacheKey = "shortEPG:\(streamID):\(boundedLimit)"
        if case .epg(let cached)? = await catalogueCache.value(for: cacheKey) { return cached }
        let data = try await request(
            action: "get_short_epg",
            extraQuery: ["stream_id": streamID, "limit": String(boundedLimit)]
        )
        let programmes = try await decodeList(EPGProgram.self, from: data, wrapperKeys: ["epg_listings", "programmes", "data"], timeZone: serverTimeZone)
        await catalogueCache.store(.epg(programmes), for: cacheKey, lifetime: 60)
        return programmes
    }

    func liveStreamURL(for channel: LiveChannel) throws -> URL? {
        try livePlaybackSource(for: channel)?.urls.first
    }

    func livePlaybackSource(for channel: LiveChannel) throws -> PlaybackSource? {
        // Xtream servers commonly advertise m3u8 and ts. Prefer HLS on tvOS.
        let advertised = Set(allowedOutputFormats.map { $0.lowercased() })
        let unknown = advertised.isEmpty
        let supportsHLS = unknown || !advertised.isDisjoint(with: ["m3u8", "hls"])
        let supportsTS = unknown || !advertised.isDisjoint(with: ["ts", "mpegts", "mpeg-ts"])
        func generated(_ ext: String) throws -> URL {
            try server.streamURL(username: credentials.username, password: credentials.password,
                                 endpoint: "live", identifier: channel.id, fileExtension: ext)
        }
        var urls: [URL] = []
        if let direct = channel.streamURL, PlaybackFormat(url: direct) == .hls { urls.append(direct) }
        if supportsHLS { urls.append(try generated("m3u8")) }
        if let direct = channel.streamURL { urls.append(direct) }
        if supportsTS { urls.append(try generated("ts")) }
        return urls.isEmpty ? nil : PlaybackSource(urls: urls)
    }

    func vodStreamURL(for movie: VODMovie) throws -> URL? {
        if let directURL = movie.streamURL { return directURL }
        return try server.streamURL(
            username: credentials.username,
            password: credentials.password,
            endpoint: "movie",
            identifier: movie.id,
            fileExtension: movie.containerExtension
        )
    }

    func episodeStreamURL(for episode: SeriesEpisode) throws -> URL? {
        if let directURL = episode.streamURL { return directURL }
        return try server.streamURL(
            username: credentials.username,
            password: credentials.password,
            endpoint: "series",
            identifier: episode.id,
            fileExtension: episode.containerExtension
        )
    }

    private func request(action: String?, categoryID: String? = nil, extraQuery: [String: String] = [:]) async throws -> Data {
        let url = try server.requestURL(
            username: credentials.username,
            password: credentials.password,
            action: action,
            categoryID: categoryID,
            extraQuery: extraQuery
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        await PlaylistNetworkMetrics.shared.begin()
        defer { Task { await PlaylistNetworkMetrics.shared.end() } }
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
                throw XtreamAPIError.providerUnavailable
            }
            return data
        } catch let error as XtreamAPIError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // URLSession errors can include the full request URL, whose query has credentials.
            // Convert them to a fixed message and never log or retain the original error.
            throw XtreamAPIError.connectionFailed
        }
    }

    private func decodeList<Model: Decodable & Sendable>(_ model: Model.Type, from data: Data,
                                                        wrapperKeys: [String], timeZone: TimeZone? = nil) async throws -> [Model] {
        let work = Task.detached(priority: .userInitiated) {
            try XtreamListDecoder.decode(model, from: data, wrapperKeys: wrapperKeys, timeZone: timeZone)
        }
        return try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
    }
}
