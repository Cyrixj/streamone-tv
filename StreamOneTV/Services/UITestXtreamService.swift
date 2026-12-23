import Foundation

#if STREAMONE_UI_TESTING
/// Invented content for interface tests. It is not part of release builds.
struct UITestXtreamService: XtreamServicing {
    static var isShowcase: Bool {
        ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1"
    }

    static let showcaseChannels = [
        LiveChannel(id: "showcase-3", name: "GL| North Shore", categoryID: "test-news"),
        LiveChannel(id: "showcase-4", name: "Harbor Weather", categoryID: "test-news"),
        LiveChannel(id: "showcase-5", name: "Public Arts", categoryID: "test-news"),
        LiveChannel(id: "showcase-6", name: "Night Radio", categoryID: "test-news"),
        LiveChannel(id: "showcase-7", name: "City Desk", categoryID: "test-news"),
        LiveChannel(id: "showcase-8", name: "AL| Coast TV GOLD RAW", categoryID: "test-news"),
        LiveChannel(id: "showcase-9", name: "Arena 1 HD", categoryID: "test-news")
    ]

    var accountScope: String {
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SHOWCASE"] == "1" {
            return "ui-showcase-fixture-" + (ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SCOPE"] ?? "default")
        }
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_PLAYLIST_SYNC"] == "1" {
            return "ui-playlist-sync-fixture"
        }
        return "ui-playback-fixture-" + (ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_SCOPE"] ?? "default")
    }
    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        var groups = [LiveCategory(id: "test-news", name: "News"), LiveCategory(id: "test-sports", name: "Sports")]
        #if os(iOS)
        if Self.isShowcase {
            groups += ["GL| Documentaries HD", "Nature GOLD", "AL| Regional RAW", "Music", "Kids Corner", "Weather"].enumerated()
                .map { LiveCategory(id: "showcase-group-\($0.offset)", name: $0.element) }
        }
        #endif
        return groups
    }

    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        var channels = [
            LiveChannel(id: "test-1", name: "Test Channel One", logoURL: artwork(1), categoryID: "test-news", streamURL: fixtureURL,
                        addedAt: Date(timeIntervalSince1970: 1_700_000_000)),
            LiveChannel(id: "test-2", name: "Test Channel Two", logoURL: artwork(2), categoryID: "test-sports", streamURL: fixtureURL,
                        addedAt: Date(timeIntervalSince1970: 1_700_000_100))
        ]
        if Self.isShowcase {
            channels += Self.showcaseChannels.map { channel in
                LiveChannel(id: channel.id, name: channel.name, logoURL: channel.logoURL, categoryID: channel.categoryID,
                            streamURL: fixtureURL)
            }
        }
        if ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_LARGE_LIBRARY"] == "1" {
            channels += (2..<57_000).map { index in
                LiveChannel(id: "generated-\(index)", name: "Test Live \(index)",
                    categoryID: index.isMultiple(of: 2) ? "test-news" : "test-sports")
            }
        }
        return channels
    }

    private var fixtureURL: URL {
        let failing = ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_BAD_PLAYBACK"] == "1"
        return URL(string: "http://127.0.0.1:18769/" + (failing ? "missing" : "fixture.m3u8"))!
    }
    private func backdrop(_ number: Int) -> String { "http://127.0.0.1:18769/backdrop-\(number).png" }
    private func artwork(_ number: Int) -> URL { URL(string: "http://127.0.0.1:18769/artwork-\(number).png")! }

    func fetchVODCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-films", name: "Films")]
    }

    func fetchVODMovies(categoryID: String?) async throws -> [VODMovie] {
        var fixtures: [[String: String]] = [
            ["stream_id": "movie-1", "name": "Fixture Film", "category_id": "test-films",
             "stream_url": "http://127.0.0.1:18769/" + (ProcessInfo.processInfo.environment["STREAMONE_UI_TESTING_LONG_FILM"] == "1" ? "fixture-long.mkv" : "fixture.mp4"),
             "stream_icon": artwork(1).absoluteString,
             "backdrop_path": backdrop(1), "rating": "7.84",
             "added": "1700000000", "plot": "An original test fixture.", "genre": "Fixture"]
        ]
        if Self.isShowcase {
            for (index, title) in ["Firefly Coast", "Early Morning Ride", "Across the Sound", "Field Notes", "Cloud Atlas Station"].enumerated() {
                fixtures.append(["stream_id": "showcase-film-\(index)", "name": title + (index == 0 ? " (2024)" : ""), "category_id": "test-films",
                                 // One film has only a poster.
                                 "backdrop_path": index == 1 ? "" : backdrop(2 + index % 2), "rating": "6.\(index)",
                                 "stream_icon": artwork(2 + index % 2).absoluteString, "added": String(1_699_999_999 - index)])
            }
        }
        return try JSONDecoder().decode([VODMovie].self, from: JSONSerialization.data(withJSONObject: fixtures))
    }

    func fetchVODDetails(movieID: String) async throws -> VODMovie {
        let movies = try await fetchVODMovies(categoryID: nil)
        return movies.first { $0.id == movieID } ?? movies[0]
    }

    func fetchSeriesCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "test-shows", name: "Shows")]
    }

    func fetchSeries(categoryID: String?) async throws -> [TVSeries] {
        [try JSONDecoder().decode(TVSeries.self, from: Data("""
        {"series_id":"series-1","name":"Fixture Series","category_id":"test-shows","cover":"\(artwork(2).absoluteString)","last_modified":"1700000000","plot":"An original series fixture."}
        """.utf8))]
    }

    func fetchSeriesDetails(seriesID: String) async throws -> SeriesDetails {
        try XtreamSeriesInfoParser.parse(Data(#"{"info":{"name":"Fixture Series","genre":"Drama","backdrop_path":["http://127.0.0.1:18769/backdrop-2.png"]},"episodes":{"1":[{"id":"ep-1","title":"Pilot","episode_num":1,"stream_url":"http://127.0.0.1:18769/fixture.mp4"}],"2":[{"id":"ep-2","title":"Return","episode_num":1,"stream_url":"http://127.0.0.1:18769/fixture.mp4"}]}}"#.utf8))
    }

    func fetchShortEPG(streamID: String, limit: Int) async throws -> [EPGProgram] {
        let now = Int(Date().timeIntervalSince1970)
        #if os(iOS)
        if Self.isShowcase, limit > 4 { return try Self.evening(streamID, now: now) }
        #endif
        let json = "[{\"stream_id\":\"\(streamID)\",\"title\":\"Tm93IFNob3c=\",\"start_timestamp\":\"\(now - 60)\",\"stop_timestamp\":\"\(now + 3600)\"},{\"stream_id\":\"\(streamID)\",\"title\":\"TGF0ZXIgU2hvdw==\",\"start_timestamp\":\"\(now + 3600)\",\"stop_timestamp\":\"\(now + 7200)\"}]"
        return try XtreamListDecoder.decode(EPGProgram.self, from: Data(json.utf8), wrapperKeys: ["epg_listings"])
    }

    #if os(iOS)
    /// A made-up evening for the guide. Each channel has its own times, and one has none.
    private static func evening(_ streamID: String, now: Int) throws -> [EPGProgram] {
        guard streamID != "showcase-6" else { return [] }
        let number = Int(String(streamID.last ?? "0")) ?? 0
        let titles = ["Now Show", "Later Show", "Panorama", "City Stories", "Jazz Hour", "Night Train", "River Life", "Late News"]
        let lengths = [55, 30, 90, 45, 60, 15, 75, 40]
        var start = now / 1_800 * 1_800 - 300 * number
        let rows = titles.enumerated().map { index, title -> [String: String] in
            let end = start + 60 * lengths[(index + number) % lengths.count] + (index == 0 ? 2_400 : 0)
            defer { start = end }
            return ["stream_id": streamID, "title": Data(title.utf8).base64EncodedString(),
                    "start_timestamp": String(start), "stop_timestamp": String(end)]
        }
        return try XtreamListDecoder.decode(EPGProgram.self, from: JSONSerialization.data(withJSONObject: rows), wrapperKeys: ["epg_listings"])
    }
    #endif
}
#endif
