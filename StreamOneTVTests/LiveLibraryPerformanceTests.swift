import XCTest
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

    private func channelFixture(count: Int) -> Data {
        let rows = (0..<count).map { index in
            "{\"stream_id\":\"channel-\(index)\",\"name\":\"Channel \(index) Sports Network\",\"category_id\":\"category-\(index % 200)\"}"
        }
        return Data("[\(rows.joined(separator: ","))]".utf8)
    }
}
