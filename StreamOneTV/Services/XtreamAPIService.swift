import Foundation

protocol XtreamServicing {
    func authenticate() async throws -> XtreamAccount
    func fetchLiveCategories() async throws -> [LiveCategory]
    func fetchLiveStreams(categoryID: String?) async throws -> [LiveChannel]
}

struct XtreamAPIService: XtreamServicing {
    let server: XtreamServerURL
    private let credentials: ProviderCredentials
    private let session: URLSession

    init(serverURL: String, credentials: ProviderCredentials, session: URLSession = .shared) throws {
        self.server = try XtreamServerURL(serverURL)
        self.credentials = credentials
        self.session = session
    }

    func authenticate() async throws -> XtreamAccount {
        let data = try await request(action: nil)
        return try XtreamAuthenticationParser.parse(data)
    }

    func fetchLiveCategories() async throws -> [LiveCategory] {
        let data = try await request(action: "get_live_categories")
        return try decodeList(LiveCategory.self, from: data, wrapperKeys: ["categories", "data"])
    }

    func fetchLiveStreams(categoryID: String? = nil) async throws -> [LiveChannel] {
        let data = try await request(action: "get_live_streams", categoryID: categoryID)
        return try decodeList(LiveChannel.self, from: data, wrapperKeys: ["streams", "channels", "data"])
    }

    private func request(action: String?, categoryID: String? = nil) async throws -> Data {
        let url = try server.requestURL(
            username: credentials.username,
            password: credentials.password,
            action: action,
            categoryID: categoryID
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
                throw XtreamAPIError.providerUnavailable
            }
            return data
        } catch let error as XtreamAPIError {
            throw error
        } catch {
            // URLSession errors can include the full request URL, whose query has credentials.
            // Convert them to a fixed message and never log or retain the original error.
            throw XtreamAPIError.connectionFailed
        }
    }

    private func decodeList<Model: Decodable>(_ model: Model.Type, from data: Data, wrapperKeys: [String]) throws -> [Model] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw XtreamAPIError.invalidResponse
        }

        let values: [Any]?
        if let array = root as? [Any] {
            values = array
        } else if let object = root as? [String: Any] {
            values = wrapperKeys.compactMap { object[$0] as? [Any] }.first
        } else {
            values = nil
        }
        guard let values else { throw XtreamAPIError.invalidResponse }

        let decoder = JSONDecoder()
        return values.compactMap { value in
            guard JSONSerialization.isValidJSONObject(value),
                  let itemData = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? decoder.decode(Model.self, from: itemData)
        }
    }
}
