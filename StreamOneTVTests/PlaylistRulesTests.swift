import XCTest
@testable import StreamOneTV

private actor PlaylistCalls {
    var ids: [String] = []
    func add(_ id: String?) { ids.append(id ?? "all") }
    func all() -> [String] { ids }
}
private struct PlaylistFixture: XtreamServicing {
    let calls: PlaylistCalls
    var ignoresCategory = false
    var accountScope: String { "playlist-test-" + (ignoresCategory ? "ignored" : "filtered") }
    func authenticate() async throws -> XtreamAccount {
        XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
    }
    func fetchLiveCategories() async throws -> [LiveCategory] {
        [LiveCategory(id: "1", name: "News"), LiveCategory(id: "2", name: "Sport"),
         LiveCategory(id: "3", name: "Film")]
    }
    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] {
        await calls.add(categoryID)
        let rows = [LiveChannel(id: "10", name: "News One", categoryID: "1"),
                    LiveChannel(id: "20", name: "Sport One", categoryID: "2"),
                    LiveChannel(id: "30", name: "Film One", categoryID: "3")]
        return ignoresCategory ? rows : rows.filter { categoryID == nil || $0.categoryID == categoryID }
    }
}

final class PlaylistRulesTests: XCTestCase {
    func testPlaylistStateIsStoredWhereAnAppleTVAllowsIt() throws {
        let suite = "StreamOneTV.test." + UUID().uuidString
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        var disk = PlaylistDisk(scope: "disk-" + UUID().uuidString, suite: suite)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].path
        XCTAssertTrue(disk.cacheFile.path.hasPrefix(caches), "Only Caches is writable on the device")

        // The identity must survive a restart before the first successful synchronization.
        let paired = PlaylistState()
        try disk.save(paired)
        XCTAssertEqual(disk.load().accountID, paired.accountID)
        XCTAssertFalse(disk.load().hasSynced)

        var synced = paired
        synced.hasSynced = true
        synced.rules.version = 4
        synced.rules.fullLibrary = false
        for index in 0..<927 { synced.rules.categories["live:\(index)"] = PlaylistCategoryRule(visible: index < 14) }
        try disk.save(synced)
        XCTAssertFalse(FileManager.default.fileExists(atPath: disk.cacheFile.path))
        XCTAssertEqual(disk.load().rules, synced.rules)
        XCTAssertTrue(disk.load().hasSynced)

        // A library too large for UserDefaults uses Caches and keeps its identity if that is emptied.
        disk.defaultsLimit = 100
        try disk.save(synced)
        XCTAssertTrue(FileManager.default.fileExists(atPath: disk.cacheFile.path))
        XCTAssertEqual(disk.load().rules, synced.rules)
        try FileManager.default.removeItem(at: disk.cacheFile)
        XCTAssertEqual(disk.load().accountID, paired.accountID)
        XCTAssertFalse(disk.load().hasSynced)
        XCTAssertEqual(disk.load().rules.version, 0)
    }

    func testVisibilityNamesGroupsAndOrdering() throws {
        var r = PlaylistRules()
        r.fullLibrary = false
        r.categories = ["live:1": .init(visible: true, name: "Local News", order: 0),
                        "live:2": .init(visible: false)]
        r.groups = [.init(id: "group1", name: "Local group", order: 0)]
        r.items = ["live:10": .init(visible: true, name: "Renamed", order: 1, groupID: "group1", favorite: true),
                   "live:11": .init(visible: false),
                   "movies:40": .init(visible: false), "series:50": .init(visible: false)]
        XCTAssertTrue(r.validated())
        let input = [LiveChannel(id: "10", name: "News", categoryID: "1"),
                     LiveChannel(id: "11", name: "Hidden", categoryID: "1"),
                     LiveChannel(id: "12", name: "Other", categoryID: "1"),
                     LiveChannel(id: "20", name: "Sport", categoryID: "2")]
        let result = PlaylistFiltering.apply(input, rules: r, kind: .live)
        XCTAssertEqual(result.map(\.id), ["10", "12"])
        XCTAssertEqual(result[0].name, "Renamed")
        XCTAssertEqual(result[0].categoryID, "custom-group1")
        XCTAssertFalse(r.itemVisible("40", category: "1", kind: .movies))
        XCTAssertFalse(r.itemVisible("50", category: "1", kind: .series))
        r.categories["movies:1"] = .init(visible: true)
        r.categories["series:1"] = .init(visible: true)
        XCTAssertFalse(r.itemVisible("40", category: "1", kind: .movies))
        XCTAssertFalse(r.itemVisible("50", category: "1", kind: .series))
        XCTAssertTrue(r.itemVisible("41", category: "1", kind: .movies))
        XCTAssertTrue(r.itemVisible("51", category: "1", kind: .series))
        XCTAssertFalse(r.categoryVisible("new", kind: .live))
        r.newCategoryPolicy = "enable"
        XCTAssertTrue(r.categoryVisible("new", kind: .live))
        XCTAssertFalse(r.categoryVisible("2", kind: .live))
        let encoded = try JSONEncoder().encode(r)
        XCTAssertEqual(try JSONDecoder().decode(PlaylistRules.self, from: encoded), r)
        r.groups = []
        XCTAssertFalse(r.validated())
    }

    func testChangesOnTheDevice() throws {
        let groups = ["1", "2", "3"].map { LiveCategory(id: $0, name: "Group " + $0) }
        var r = PlaylistRules()
        // Rules that had no effect before the first change must not hide anything after it.
        r.categories["live:2"] = PlaylistCategoryRule(visible: false, name: "Old")
        r.items["live:20"] = PlaylistItemRule(visible: false)
        r.setCategories(["1"], visible: false, kind: .live)
        XCTAssertEqual(r.orderedCategories(groups, kind: .live).map(\.name), ["Old", "Group 3"])
        XCTAssertTrue(r.itemVisible("20", category: "2", kind: .live))
        XCTAssertTrue(r.categoryVisible("added later", kind: .live))
        XCTAssertEqual(r.orderedCategories(groups, kind: .movies).count, 3)

        r.setCategories(groups.map(\.id), visible: false, kind: .live)
        XCTAssertTrue(r.orderedCategories(groups, kind: .live).isEmpty)
        XCTAssertEqual(r.sortedCategories(groups, kind: .live).count, 3)
        r.setCategories(groups.map(\.id), visible: true, kind: .live)
        XCTAssertEqual(r.orderedCategories(groups, kind: .live).count, 3)

        r.orderCategories(["3", "1", "2"], kind: .live)
        r.renameCategory("3", to: PlaylistRules.cleanName("  News\n "), kind: .live)
        XCTAssertEqual(r.orderedCategories(groups, kind: .live).map(\.name), ["News", "Group 1", "Old"])
        XCTAssertNil(PlaylistRules.cleanName(" \n"))

        r.setItems(["7", "8"], visible: false, kind: .live)
        r.setItems(["8"], visible: true, kind: .live)
        r.renameItem("8", to: "Renamed", kind: .live)
        let channels = ["7", "8"].map { LiveChannel(id: $0, name: "Channel " + $0, categoryID: "1") }
        XCTAssertEqual(PlaylistFiltering.apply(channels, rules: r, kind: .live).map(\.name), ["Renamed"])
        XCTAssertTrue(r.validated())

        r.reset(.live, categories: groups.map(\.id))
        XCTAssertEqual(r.orderedCategories(groups, kind: .live).map(\.name), groups.map(\.name))
        XCTAssertEqual(PlaylistFiltering.apply(channels, rules: r, kind: .live).count, 2)
    }

    @MainActor
    func testChangesOnTheDeviceAreSavedAndRefreshOnlyTheirKind() async {
        struct Service: XtreamServicing {
            let accountScope = "local-changes-" + UUID().uuidString
            func authenticate() async throws -> XtreamAccount {
                XtreamAccount(status: "active", expirationDate: nil, serverInfo: nil)
            }
            func fetchLiveCategories() async throws -> [LiveCategory] { [] }
            func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel] { [] }
        }
        let service = Service()
        let manager = PlaylistManager(service: service)
        let refreshed = expectation(forNotification: .streamOnePlaylistChanged, object: service.accountScope) {
            $0.userInfo?["kinds"] as? Set<PlaylistKind> == [.movies]
        }
        XCTAssertTrue(manager.change(.movies) { $0.setCategories(["5"], visible: false, kind: .movies) })
        XCTAssertEqual(manager.revision(for: .movies), 0)
        manager.applyLocalChanges()
        manager.applyLocalChanges()
        XCTAssertEqual(manager.revision(for: .movies), 1)
        XCTAssertEqual(manager.revision(for: .live), 0)
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertFalse(PlaylistManager(service: service).rules.categoryVisible("5", kind: .movies))
        UserDefaults.standard.removeObject(forKey: "StreamOneTV.playlist.state." + service.accountScope)
    }

    @MainActor
    func testCategoryRequestsAndUnsupportedProviderFallback() async throws {
        var r = PlaylistRules()
        r.fullLibrary = false
        r.categories = ["live:1": .init(visible: true), "live:2": .init(visible: false),
                        "live:3": .init(visible: false)]
        for ignores in [false, true] {
            let calls = PlaylistCalls()
            let base = PlaylistFixture(calls: calls, ignoresCategory: ignores)
            let manager = PlaylistManager(service: base, initialRules: r)
            let service = PlaylistAwareService(base: base, manager: manager)
            let rows = try await service.fetchLiveStreams(categoryID: nil)
            XCTAssertEqual(rows.map(\.id), ["10"])
            let requests = await calls.all()
            XCTAssertEqual(requests, ignores ? ["1", "all"] : ["1"])
            _ = try await service.fetchLiveStreams(categoryID: nil)
            let cached = await calls.all()
            XCTAssertEqual(cached, requests)
            let visible = await service.allowsPlaylistEPG(for: LiveChannel(id: "10", name: "News", categoryID: "1"))
            let hidden = await service.allowsPlaylistEPG(for: LiveChannel(id: "20", name: "Sport", categoryID: "2"))
            XCTAssertTrue(visible)
            XCTAssertFalse(hidden)
            let index = LiveChannelIndex(channels: rows)
            XCTAssertTrue(index.matchingPositions(categoryID: nil, favoriteIDs: nil, query: "Sport").isEmpty)
        }
    }

    func testGeneratedLibraryReduction() {
        for total in [30_000, 60_000, 100_000] {
            for active in [500, 1_000, 5_000, 10_000] {
                let rows = (0..<total).map {
                    LiveChannel(id: String($0), name: "Channel \($0)", categoryID: $0 < active ? "1" : "2")
                }
                var rules = PlaylistRules()
                rules.fullLibrary = false
                rules.categories = ["live:1": .init(visible: true), "live:2": .init(visible: false)]
                let clock = ProcessInfo.processInfo
                let baseline = autoreleasepool { () -> (Double, Double) in
                    let start = clock.systemUptime
                    let index = LiveChannelIndex(channels: rows)
                    let built = clock.systemUptime
                    XCTAssertFalse(index.matchingPositions(categoryID: nil, favoriteIDs: nil, query: "Channel 42").isEmpty)
                    return (built - start, clock.systemUptime - built)
                }
                let start = clock.systemUptime
                let filtered = PlaylistFiltering.apply(rows, rules: rules, kind: .live)
                let index = LiveChannelIndex(channels: filtered)
                let built = clock.systemUptime
                XCTAssertFalse(index.matchingPositions(categoryID: nil, favoriteIDs: nil, query: "Channel 42").isEmpty)
                XCTAssertEqual(index.count, active)
                print(String(format: "Playlist benchmark total=%d active=%d fullIndex=%.3fs fullSearch=%.3fs filter+index=%.3fs activeSearch=%.3fs",
                             total, active, baseline.0, baseline.1, built - start, clock.systemUptime - built))
            }
        }
    }

    func testGeneratedMovieAndSeriesLibraries() throws {
        let count = 30_000
        let movieJSON = "[" + (0..<count).map {
            #"{"stream_id":"\#($0)","name":"Movie \#($0)","category_id":"\#($0 < 1000 ? 1 : 2)"}"#
        }.joined(separator: ",") + "]"
        let seriesJSON = "[" + (0..<count).map {
            #"{"series_id":"\#($0)","name":"Series \#($0)","category_id":"\#($0 < 1000 ? 1 : 2)"}"#
        }.joined(separator: ",") + "]"
        var rules = PlaylistRules()
        rules.fullLibrary = false
        rules.categories = ["movies:1": .init(visible: true), "series:1": .init(visible: true)]
        let start = Date()
        let movies = try JSONDecoder().decode([VODMovie].self, from: Data(movieJSON.utf8))
        let series = try JSONDecoder().decode([TVSeries].self, from: Data(seriesJSON.utf8))
        XCTAssertEqual(PlaylistFiltering.apply(movies, rules: rules, kind: .movies).count, 1000)
        XCTAssertEqual(PlaylistFiltering.apply(series, rules: rules, kind: .series).count, 1000)
        print("Generated movies+series decode and filter \(Date().timeIntervalSince(start))s")
    }
}
