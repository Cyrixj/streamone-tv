import XCTest
import Darwin
@testable import StreamOneTV

final class LiveLibraryPerformanceTests: XCTestCase {
    func testGeneratedLibrariesAtOneTenAndThirtyThousandChannels() throws {
        for count in [1_000, 10_000, 30_000] {
            let data = channelFixture(count: count)
            let channels = try XtreamListDecoder.decode(LiveChannel.self, from: data, wrapperKeys: ["streams"])
            let index = LiveChannelIndex(channels: channels)
            let category = index.matching(categoryID: "category-42", favoriteIDs: nil)

            XCTAssertEqual(channels.count, count)
            XCTAssertEqual(category.count, (count + 199) / 200)
            XCTAssertEqual(index.count, count)
        }
    }

    func testGeneratedHundredsOfCategoriesDecode() throws {
        let json = (0..<300).map { "{\"category_id\":\"\($0)\",\"category_name\":\"Generated Category \($0)\"}" }
        let data = Data("[\(json.joined(separator: ","))]".utf8)
        let categories = try XtreamListDecoder.decode(LiveCategory.self, from: data, wrapperKeys: ["categories"])
        XCTAssertEqual(categories.count, 300)
    }

    func testGeneratedThirtyThousandMovieAndSeriesLibrariesDecode() throws {
        let movieRows = (0..<30_000).map { "{\"stream_id\":\"movie-\($0)\",\"name\":\"Movie \($0)\",\"category_id\":\"category-\($0 % 300)\"}" }
        let movieData = Data("[\(movieRows.joined(separator: ","))]".utf8)
        let movies = try XtreamListDecoder.decode(VODMovie.self, from: movieData, wrapperKeys: ["streams"])
        XCTAssertEqual(movies.count, 30_000)

        let seriesRows = (0..<30_000).map { "{\"series_id\":\"series-\($0)\",\"name\":\"Series \($0)\",\"category_id\":\"category-\($0 % 300)\"}" }
        let seriesData = Data("[\(seriesRows.joined(separator: ","))]".utf8)
        let series = try XtreamListDecoder.decode(TVSeries.self, from: seriesData, wrapperKeys: ["series"])
        XCTAssertEqual(series.count, 30_000)
    }

    func testPerformanceDecodeThirtyThousandChannels() {
        let data = channelFixture(count: 30_000)
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            do {
                let channels = try XtreamListDecoder.decode(LiveChannel.self, from: data, wrapperKeys: ["streams"])
                XCTAssertEqual(channels.count, 30_000)
            } catch {
                XCTFail("Generated channel fixture did not decode: \(error)")
            }
        }
    }

    func testPerformanceBuildAndSearchThirtyThousandChannelIndex() {
        let data = channelFixture(count: 30_000)
        let channels = try! XtreamListDecoder.decode(LiveChannel.self, from: data, wrapperKeys: ["streams"])
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let index = LiveChannelIndex(channels: channels)
            let results = index.matching(categoryID: "category-42", favoriteIDs: nil, query: "channel 1242")
            XCTAssertFalse(results.isEmpty)
        }
    }

    @MainActor
    func testLargeLibraryBenchmarksAndMainActorHeartbeat() async throws {
        let heartbeat = Task { @MainActor () -> Double in
            var previous = ProcessInfo.processInfo.systemUptime
            var maximum = 0.0
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 16_000_000) } catch { break }
                let now = ProcessInfo.processInfo.systemUptime
                maximum = max(maximum, now - previous)
                previous = now
            }
            return maximum
        }
        let work = Task.detached(priority: .userInitiated) {
            try [30_000, 60_000, 100_000].map { try LibraryBenchmarks.run(channels: $0) }
        }
        let results = try await work.value
        heartbeat.cancel()
        let largestGap = await heartbeat.value
        for result in results {
            XCTAssertEqual(result.count, result.decoded)
            XCTAssertGreaterThan(result.matches, 0)
            print(String(format: "PERF channels=%d decode=%.3fs index=%.3fs filter=%.3fs processRSS=%lluKiB",
                         result.count, result.decode, result.index, result.filter, result.resident / 1024))
        }
        print(String(format: "PERF mainActorMaximumHeartbeatGap=%.3fs", largestGap))
    }

    func testLargeMovieAndSeriesFixtures() throws {
        let count = 60_000
        let movies = (0..<count).map { "{\"stream_id\":\"movie-\($0)\",\"name\":\"Movie \($0)\",\"category_id\":\"c\($0 % 300)\"}" }
        let movieData = Data("[\(movies.joined(separator: ","))]".utf8)
        let start = ProcessInfo.processInfo.systemUptime
        let decodedMovies = try XtreamListDecoder.decode(VODMovie.self, from: movieData, wrapperKeys: ["streams"])
        let movieTime = ProcessInfo.processInfo.systemUptime - start
        let series = (0..<count).map { "{\"series_id\":\"series-\($0)\",\"name\":\"Series \($0)\",\"category_id\":\"c\($0 % 300)\"}" }
        let seriesData = Data("[\(series.joined(separator: ","))]".utf8)
        let seriesStart = ProcessInfo.processInfo.systemUptime
        let decodedSeries = try XtreamListDecoder.decode(TVSeries.self, from: seriesData, wrapperKeys: ["series"])
        let seriesTime = ProcessInfo.processInfo.systemUptime - seriesStart
        XCTAssertEqual(decodedMovies.count, count)
        XCTAssertEqual(decodedSeries.count, count)
        print(String(format: "PERF movies=%d decode=%.3fs series=%d decode=%.3fs", count, movieTime, count, seriesTime))
    }

    func testComparePreviousAndCurrentIndexOnSameFixture() throws {
        let data = channelFixture(count: 30_000)
        let decodeStart = ProcessInfo.processInfo.systemUptime
        let channels = try XtreamListDecoder.decode(LiveChannel.self, from: data, wrapperKeys: ["streams"])
        let decodeSeconds = ProcessInfo.processInfo.systemUptime - decodeStart
        let before = autoreleasepool { () -> (Double, Double, Int, UInt64) in
            let start = ProcessInfo.processInfo.systemUptime
            let index = PreviousChannelIndex(channels)
            let built = ProcessInfo.processInfo.systemUptime
            let matches = index.matching(category: "category-42", query: "channel 1242")
            return (built - start, ProcessInfo.processInfo.systemUptime - built, matches.count,
                    LibraryBenchmarks.residentBytes())
        }
        let after = autoreleasepool { () -> (Double, Double, Int, UInt64) in
            let start = ProcessInfo.processInfo.systemUptime
            let index = LiveChannelIndex(channels: channels)
            let built = ProcessInfo.processInfo.systemUptime
            let matches = index.matchingPositions(categoryID: "category-42", favoriteIDs: nil, query: "channel 1242")
            return (built - start, ProcessInfo.processInfo.systemUptime - built, matches.count,
                    LibraryBenchmarks.residentBytes())
        }
        XCTAssertGreaterThan(before.2, 0)
        XCTAssertEqual(before.2, after.2)
        print(String(format: "PERF comparison channels=30000 decode=%.3fs oldIndex=%.3fs newIndex=%.3fs oldFilter=%.3fs newFilter=%.3fs oldRSS=%lluKiB newRSS=%lluKiB",
                     decodeSeconds, before.0, after.0, before.1, after.1, before.3 / 1024, after.3 / 1024))
    }

    private func channelFixture(count: Int) -> Data {
        let rows = (0..<count).map { index in
            "{\"stream_id\":\"channel-\(index)\",\"name\":\"Channel \(index) Sports Network\",\"category_id\":\"category-\(index % 200)\"}"
        }
        return Data("[\(rows.joined(separator: ","))]".utf8)
    }
}

private struct LibraryBenchmarkResult: Sendable {
    let count: Int
    let decoded: Int
    let matches: Int
    let decode: Double
    let index: Double
    let filter: Double
    let resident: UInt64
}

private enum LibraryBenchmarks {
    static func run(channels count: Int) throws -> LibraryBenchmarkResult {
        let rows = (0..<count).map { "{\"stream_id\":\"channel-\($0)\",\"name\":\"Channel \($0) Sports Network\",\"category_id\":\"category-\($0 % 200)\"}" }
        let data = Data("[\(rows.joined(separator: ","))]".utf8)
        let start = ProcessInfo.processInfo.systemUptime
        let channels = try XtreamListDecoder.decode(LiveChannel.self, from: data, wrapperKeys: ["streams"])
        let decodedAt = ProcessInfo.processInfo.systemUptime
        let index = LiveChannelIndex(channels: channels)
        let indexedAt = ProcessInfo.processInfo.systemUptime
        let matches = index.matchingPositions(categoryID: "category-42", favoriteIDs: nil, query: "channel 1242")
        let filteredAt = ProcessInfo.processInfo.systemUptime
        return LibraryBenchmarkResult(count: count, decoded: channels.count, matches: matches.count,
                                      decode: decodedAt - start, index: indexedAt - decodedAt,
                                      filter: filteredAt - indexedAt, resident: residentBytes())
    }

    static func residentBytes() -> UInt64 {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }
}

// The previous production index, retained only for a same-run comparison.
private struct PreviousChannelIndex {
    let channels: [LiveChannel]
    let allPositions: [Int]
    let ids: [String: Int]
    let categories: [String: [Int]]
    let names: [String]
    let grams: [String: [Int]]

    init(_ channels: [LiveChannel]) {
        self.channels = channels
        allPositions = Array(channels.indices)
        var categories: [String: [Int]] = [:]
        var ids: [String: Int] = [:]
        var names: [String] = []
        var grams: [String: [Int]] = [:]
        for (position, channel) in channels.enumerated() {
            ids[channel.id] = position
            if let category = channel.categoryID { categories[category, default: []].append(position) }
            let name = Self.normalize(channel.name)
            names.append(name)
            let characters = Array(name)
            guard characters.count >= 3 else { continue }
            var seen = Set<String>()
            for start in 0...(characters.count - 3) {
                let gram = String(characters[start..<(start + 3)])
                if seen.insert(gram).inserted { grams[gram, default: []].append(position) }
            }
        }
        self.categories = categories
        self.ids = ids
        self.names = names
        self.grams = grams
    }

    func matching(category: String?, query: String, favorites: Set<String>? = nil) -> [Int] {
        let needle = Self.normalize(query).trimmingCharacters(in: .whitespacesAndNewlines)
        let characters = Array(needle)
        guard characters.count >= 3 else { return [] }
        var queryGrams = Set<String>()
        for start in 0...(characters.count - 3) {
            queryGrams.insert(String(characters[start..<(start + 3)]))
        }
        let lists = queryGrams.compactMap { grams[$0] }.sorted { $0.count < $1.count }
        guard let first = lists.first else { return [] }
        var positions = Set(first)
        for list in lists.dropFirst() { positions.formIntersection(list) }
        let categoryPositions = category.map { categories[$0] ?? [] } ?? allPositions
        let favoritePositions = favorites.map { $0.compactMap { ids[$0] }.sorted() }
        let queryPositions = positions.sorted()
        let candidates = [categoryPositions, favoritePositions, queryPositions].compactMap { $0 }
            .min(by: { $0.count < $1.count }) ?? categoryPositions
        return candidates.filter {
            (category == nil || channels[$0].categoryID == category) &&
            (favorites?.contains(channels[$0].id) ?? true) && names[$0].contains(needle)
        }
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
