import Foundation

struct LiveCategory: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let parentID: String?

    init(id: String, name: String, parentID: String? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case categoryID = "category_id"
        case name
        case categoryName = "category_name"
        case parentID = "parent_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = flexibleString(container, forKey: .categoryID) ?? flexibleString(container, forKey: .id) else {
            throw DecodingError.dataCorruptedError(forKey: .categoryID, in: container, debugDescription: "Missing category identifier")
        }
        self.id = id
        let decodedName = flexibleString(container, forKey: .categoryName) ?? flexibleString(container, forKey: .name)
        self.name = decodedName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Category \(id)"
        self.parentID = flexibleString(container, forKey: .parentID)
    }
}

func flexibleString<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, forKey key: Key) -> String? {
    // Avoid constructing keyNotFound errors for the many optional aliases absent
    // from normal Xtream rows. Large catalogues contain tens of thousands of these.
    guard container.contains(key) else { return nil }
    if let value = try? container.decode(String.self, forKey: key) { return value }
    if let value = try? container.decode(Int64.self, forKey: key) { return String(value) }
    if let value = try? container.decode(Double.self, forKey: key) { return String(value) }
    return nil
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
