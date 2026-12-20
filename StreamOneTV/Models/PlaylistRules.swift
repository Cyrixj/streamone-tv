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
    var logoPNG: String?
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

    func hasSameLibrary(as other: PlaylistRules) -> Bool {
        guard fullLibrary == other.fullLibrary, newCategoryPolicy == other.newCategoryPolicy,
              categories == other.categories, groups == other.groups else { return false }
        func structural(_ value: PlaylistItemRule?) -> PlaylistItemRule {
            var result = value ?? PlaylistItemRule()
            result.favorite = nil
            return result
        }
        for (key, rule) in items where structural(rule) != structural(other.items[key]) { return false }
        for (key, rule) in other.items where items[key] == nil && structural(rule) != structural(nil) { return false }
        return true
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
        func validLogo(_ value: String) -> Bool {
            guard value.utf8.count <= 270000, let data = Data(base64Encoded: value),
                  (24...200000).contains(data.count) else { return false }
            let bytes = [UInt8](data.prefix(24))
            guard Array(bytes[0..<8]) == [137, 80, 78, 71, 13, 10, 26, 10],
                  Array(bytes[12..<16]) == [73, 72, 68, 82] else { return false }
            func dimension(_ start: Int) -> Int {
                bytes[start..<(start + 4)].reduce(0) { ($0 << 8) | Int($1) }
            }
            return (1...256).contains(dimension(16)) && (1...256).contains(dimension(20))
        }
        guard items.values.filter({ $0.logoPNG != nil }).count <= 100 else { return false }
        return categories.allSatisfy { validKey($0.key) && validName($0.value.name) && ($0.value.order ?? 0) >= 0 }
            && items.allSatisfy { key, rule in
                validKey(key) && validName(rule.name) && (rule.order ?? 0) >= 0 &&
                (rule.groupID == nil || (key.hasPrefix("live:") && groupIDs.contains(rule.groupID!))) &&
                (rule.logoPNG == nil || (key.hasPrefix("live:") && validLogo(rule.logoPNG!)))
            }
    }

    func orderedCategories(_ source: [LiveCategory], kind: PlaylistKind) -> [LiveCategory] {
        sortedCategories(source.filter { categoryVisible($0.id, kind: kind) }, kind: kind)
    }

    /// In the chosen order and with the chosen names, also when hidden.
    func sortedCategories(_ source: [LiveCategory], kind: PlaylistKind) -> [LiveCategory] {
        source.enumerated().sorted {
            let a = categories[kind.key($0.element.id)]?.order ?? Int.max
            let b = categories[kind.key($1.element.id)]?.order ?? Int.max
            return a == b ? $0.offset < $1.offset : a < b
        }.map {
            let c = $0.element
            return LiveCategory(id: c.id, name: categories[kind.key(c.id)]?.name ?? c.name, parentID: c.parentID)
        }
    }
}

/// Changes made in the iPhone app itself.
extension PlaylistRules {
    static func cleanName(_ name: String) -> String? {
        let kept = String(String.UnicodeScalarView(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let result = String(kept.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        return result.isEmpty ? nil : result
    }

    /// Everything is shown until the first change. Groups that the provider adds later are shown too.
    private mutating func startLocalChanges() {
        guard fullLibrary else { return }
        fullLibrary = false
        newCategoryPolicy = "enable"
        for key in Array(categories.keys) { categories[key]?.visible = true }
        for key in Array(items.keys) { items[key]?.visible = nil }
    }

    private mutating func changeCategory(_ id: String, _ kind: PlaylistKind, _ change: (inout PlaylistCategoryRule) -> Void) {
        var rule = categories[kind.key(id)] ?? PlaylistCategoryRule(visible: categoryVisible(id, kind: kind))
        change(&rule)
        categories[kind.key(id)] = rule
    }

    private mutating func changeItem(_ id: String, _ kind: PlaylistKind, _ change: (inout PlaylistItemRule) -> Void) {
        var rule = items[kind.key(id)] ?? PlaylistItemRule()
        change(&rule)
        items[kind.key(id)] = rule == PlaylistItemRule() ? nil : rule
    }

    mutating func setCategories(_ ids: [String], visible: Bool, kind: PlaylistKind) {
        startLocalChanges()
        for id in ids { changeCategory(id, kind) { $0.visible = visible } }
    }

    mutating func setItems(_ ids: [String], visible: Bool, kind: PlaylistKind) {
        startLocalChanges()
        for id in ids { changeItem(id, kind) { $0.visible = visible ? nil : false } }
    }

    mutating func renameCategory(_ id: String, to name: String?, kind: PlaylistKind) {
        startLocalChanges()
        changeCategory(id, kind) { $0.name = name }
    }

    mutating func renameItem(_ id: String, to name: String?, kind: PlaylistKind) {
        startLocalChanges()
        changeItem(id, kind) { $0.name = name }
    }

    /// `ids` holds every group in its new order.
    mutating func orderCategories(_ ids: [String], kind: PlaylistKind) {
        startLocalChanges()
        for (position, id) in ids.enumerated() { changeCategory(id, kind) { $0.order = position } }
    }

    /// Back to the provider's names and order, with everything shown.
    mutating func reset(_ kind: PlaylistKind, categories ids: [String]) {
        startLocalChanges()
        let prefix = kind.rawValue + ":"
        categories = categories.filter { !$0.key.hasPrefix(prefix) }
        items = items.filter { !$0.key.hasPrefix(prefix) }
        if newCategoryPolicy != "enable" { setCategories(ids, visible: true, kind: kind) }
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
        result.reserveCapacity(rules.fullLibrary ? source.count : min(source.count, 10_000))
        for (position, original) in source.enumerated() {
            guard !Task.isCancelled else { return [] }
            guard rules.itemVisible(original.id, category: original.categoryID, kind: kind),
                  seen.insert(original.id).inserted else { continue }
            let rule = rules.items[kind.key(original.id)]
            var item = original
            if let name = rule?.name { item.name = name }
            if kind == .live, let group = rule?.groupID {
                if var channel = item as? LiveChannel {
                    channel.playlistSourceCategoryID = channel.categoryID
                    channel.categoryID = "custom-" + group
                    if let updated = channel as? T { item = updated }
                }
            }
            if kind == .live, let logo = rule?.logoPNG, var channel = item as? LiveChannel {
                channel.customLogoData = Data(base64Encoded: logo)
                if let updated = channel as? T { item = updated }
            }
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
