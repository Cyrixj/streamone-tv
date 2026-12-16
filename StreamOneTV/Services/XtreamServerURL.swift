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

    func requestURL(
        username: String,
        password: String,
        action: String? = nil,
        categoryID: String? = nil,
        extraQuery: [String: String] = [:]
    ) throws -> URL {
        guard var components = URLComponents(url: playerAPIURL, resolvingAgainstBaseURL: false) else {
            throw XtreamAPIError.invalidServerAddress
        }
        var queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password)
        ]
        if let action { queryItems.append(URLQueryItem(name: "action", value: action)) }
        if let categoryID { queryItems.append(URLQueryItem(name: "category_id", value: categoryID)) }
        queryItems.append(contentsOf: extraQuery.keys.sorted().compactMap { key in
            extraQuery[key].map { URLQueryItem(name: key, value: $0) }
        })
        components.queryItems = queryItems
        guard let url = components.url else { throw XtreamAPIError.invalidServerAddress }
        return url
    }

    func streamURL(username: String, password: String, endpoint: String, identifier: String, fileExtension: String) throws -> URL {
        guard ["live", "movie", "series"].contains(endpoint),
              !identifier.isEmpty,
              !fileExtension.isEmpty,
              fileExtension.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").inverted) == nil else {
            throw XtreamAPIError.invalidServerAddress
        }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw XtreamAPIError.invalidServerAddress
        }
        let allowedPathCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let pathParts = [endpoint, username, password, "\(identifier).\(fileExtension)"]
        let encodedParts = pathParts.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowedPathCharacters) }
        guard encodedParts.count == pathParts.count else { throw XtreamAPIError.invalidServerAddress }
        let basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let appendedPath = (basePath.isEmpty ? [] : [basePath]) + encodedParts
        components.percentEncodedPath = "/" + appendedPath.joined(separator: "/")
        components.queryItems = nil
        guard let url = components.url else { throw XtreamAPIError.invalidServerAddress }
        return url
    }
}
