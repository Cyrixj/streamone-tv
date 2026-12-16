import Foundation

enum PlaylistKind: String, Codable, CaseIterable, Sendable {
    case live, movies, series
    func key(_ id: String) -> String { rawValue + ":" + id }
}

struct PlaylistCategoryRule: Codable, Equatable, Sendable {
    var visible: Bool
    var name: String?
    var order: Int?
}

struct PlaylistItemRule: Codable, Equatable, Sendable {
    var visible: Bool?
    var name: String?
    var order: Int?
    var groupID: String?
    var favorite: Bool?
}

struct PlaylistGroup: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var order: Int
}

struct PlaylistRules: Codable, Equatable, Sendable {
    var format = 1
    var version = 0
    var fullLibrary = true
    var newCategoryPolicy = "review"
    var categories: [String: PlaylistCategoryRule] = [:]
    var items: [String: PlaylistItemRule] = [:]
    var groups: [PlaylistGroup] = []

    func categoryVisible(_ id: String?, kind: PlaylistKind) -> Bool {
        if fullLibrary { return true }
        guard let id else { return newCategoryPolicy == "enable" }
        return categories[kind.key(id)]?.visible ?? (newCategoryPolicy == "enable")
    }

    func itemVisible(_ id: String, category: String?, kind: PlaylistKind) -> Bool {
        fullLibrary || (categoryVisible(category, kind: kind) && items[kind.key(id)]?.visible != false)
    }

    func validated() -> Bool {
        func validID(_ s: String) -> Bool {
            !s.isEmpty && s.utf8.count <= 128 && s.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
            }
        }
        func validName(_ s: String?) -> Bool {
            guard let s else { return true }
            return !s.isEmpty && s.count <= 256 && s.rangeOfCharacter(from: .controlCharacters) == nil
        }
        func validKey(_ s: String) -> Bool {
            let parts = s.split(separator: ":", maxSplits: 1).map(String.init)
            return parts.count == 2 && PlaylistKind(rawValue: parts[0]) != nil && validID(parts[1])
        }
        guard format == 1, version >= 0, ["enable", "hide", "review"].contains(newCategoryPolicy),
              categories.count <= 10000, items.count <= 300000, groups.count <= 1000,
              Set(groups.map(\.id)).count == groups.count,
              groups.allSatisfy({ validID($0.id) && validName($0.name) && $0.order >= 0 }) else { return false }
        let groupIDs = Set(groups.map(\.id))
        return categories.allSatisfy { validKey($0.key) && validName($0.value.name) && ($0.value.order ?? 0) >= 0 }
            && items.allSatisfy { key, rule in
                validKey(key) && validName(rule.name) && (rule.order ?? 0) >= 0 &&
                (rule.groupID == nil || (key.hasPrefix("live:") && groupIDs.contains(rule.groupID!)))
            }
    }

    func orderedCategories(_ source: [LiveCategory], kind: PlaylistKind) -> [LiveCategory] {
        let visible = source.enumerated().filter { categoryVisible($0.element.id, kind: kind) }
        return visible.sorted {
            let a = categories[kind.key($0.element.id)]?.order ?? Int.max
            let b = categories[kind.key($1.element.id)]?.order ?? Int.max
            return a == b ? $0.offset < $1.offset : a < b
        }.map {
            let c = $0.element
            return LiveCategory(id: c.id, name: categories[kind.key(c.id)]?.name ?? c.name, parentID: c.parentID)
        }
    }
}

protocol PlaylistEntry: Sendable {
    var id: String { get }
    var name: String { get set }
    var categoryID: String? { get set }
}

extension LiveChannel: PlaylistEntry {}
extension VODMovie: PlaylistEntry {}
extension TVSeries: PlaylistEntry {}

enum PlaylistFiltering {
    static func apply<T: PlaylistEntry>(_ source: [T], rules: PlaylistRules, kind: PlaylistKind) -> [T] {
        var seen = Set<String>()
        var result: [(Int, T, Int?)] = []
        result.reserveCapacity(source.count)
        for (position, original) in source.enumerated() {
            guard !Task.isCancelled else { return [] }
            guard seen.insert(original.id).inserted,
                  rules.itemVisible(original.id, category: original.categoryID, kind: kind) else { continue }
            let rule = rules.items[kind.key(original.id)]
            var item = original
            if let name = rule?.name { item.name = name }
            if kind == .live, let group = rule?.groupID { item.categoryID = "custom-" + group }
            result.append((position, item, rule?.order))
        }
        if result.contains(where: { $0.2 != nil }) {
            result.sort {
                let a = $0.2 ?? Int.max, b = $1.2 ?? Int.max
                return a == b ? $0.0 < $1.0 : a < b
            }
        }
        return result.map { $0.1 }
    }
}
