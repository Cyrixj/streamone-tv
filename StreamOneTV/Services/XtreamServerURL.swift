import Foundation

struct XtreamServerURL: Equatable {
    let baseURL: URL
    let playerAPIURL: URL

    var usesInsecureHTTP: Bool { baseURL.scheme?.lowercased() == "http" }

    init(_ input: String) throws {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw XtreamAPIError.invalidServerAddress }

        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw XtreamAPIError.invalidServerAddress
        }

        components.scheme = scheme
        let pathSegments = components.percentEncodedPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        let baseSegments: [String]
        if pathSegments.last?.lowercased() == "player_api.php" {
            baseSegments = Array(pathSegments.dropLast())
        } else {
            baseSegments = pathSegments
        }
        let basePath = baseSegments.isEmpty ? "" : "/" + baseSegments.joined(separator: "/")
        components.percentEncodedPath = basePath
        guard let baseURL = components.url else { throw XtreamAPIError.invalidServerAddress }
        self.baseURL = baseURL

        components.percentEncodedPath = basePath + "/player_api.php"
        guard let playerAPIURL = components.url else { throw XtreamAPIError.invalidServerAddress }
        self.playerAPIURL = playerAPIURL
    }

    func requestURL(username: String, password: String, action: String? = nil, categoryID: String? = nil) throws -> URL {
        guard var components = URLComponents(url: playerAPIURL, resolvingAgainstBaseURL: false) else {
            throw XtreamAPIError.invalidServerAddress
        }
        var queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password)
        ]
        if let action { queryItems.append(URLQueryItem(name: "action", value: action)) }
        if let categoryID { queryItems.append(URLQueryItem(name: "category_id", value: categoryID)) }
        components.queryItems = queryItems
        guard let url = components.url else { throw XtreamAPIError.invalidServerAddress }
        return url
    }
}
