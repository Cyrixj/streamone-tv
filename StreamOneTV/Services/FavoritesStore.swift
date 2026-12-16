import Foundation

struct FavoritesStore {
    private let storageKey: String
    private let defaults: UserDefaults

    init(accountScope: String, namespace: String = "live", defaults: UserDefaults = .standard) {
        let prefix = namespace == "live" ? "StreamOneTV.favorites.v1" : "StreamOneTV.\(namespace).favorites.v1"
        self.storageKey = "\(prefix).\(accountScope)"
        self.defaults = defaults
    }

    func load() -> Set<String> {
        Set(defaults.stringArray(forKey: storageKey) ?? [])
    }

    func save(_ favoriteIDs: Set<String>) {
        defaults.set(favoriteIDs.sorted(), forKey: storageKey)
    }

    func delete() {
        defaults.removeObject(forKey: storageKey)
    }
}
