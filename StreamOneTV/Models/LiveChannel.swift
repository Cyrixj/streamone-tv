import Foundation

struct LiveChannel: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    let logoURL: URL?
    var categoryID: String?
    let streamURL: URL?
    let channelNumber: String?
    var addedAt: Date? = nil
    var customLogoData: Data? = nil
    var playlistSourceCategoryID: String? = nil

    init(id: String, name: String, logoURL: URL? = nil, categoryID: String? = nil, streamURL: URL? = nil, channelNumber: String? = nil, addedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.logoURL = logoURL
        self.categoryID = categoryID
        self.streamURL = streamURL
        self.channelNumber = channelNumber
        self.addedAt = addedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case streamID = "stream_id"
        case name
        case streamIcon = "stream_icon"
        case logo
        case icon
        case categoryID = "category_id"
        case streamURL = "stream_url"
        case directSource = "direct_source"
        case url
        case number = "num"
        case added
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = flexibleString(container, forKey: .streamID) ?? flexibleString(container, forKey: .id) else {
            throw DecodingError.dataCorruptedError(forKey: .streamID, in: container, debugDescription: "Missing stream identifier")
        }
        self.id = id
        self.name = (flexibleString(container, forKey: .name)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Channel \(id)"
        self.logoURL = validAbsoluteURL(
            flexibleString(container, forKey: .streamIcon)
                ?? flexibleString(container, forKey: .logo)
                ?? flexibleString(container, forKey: .icon)
        )
        self.categoryID = flexibleString(container, forKey: .categoryID)
        self.streamURL = [CodingKeys.streamURL, .directSource, .url].compactMap {
            validAbsoluteURL(flexibleString(container, forKey: $0))
        }.first
        self.channelNumber = flexibleString(container, forKey: .number)
        self.addedAt = providerAddedDate(flexibleString(container, forKey: .added))
    }
}

private func validAbsoluteURL(_ raw: String?) -> URL? {
    guard let raw, let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else {
        return nil
    }
    return url
}
