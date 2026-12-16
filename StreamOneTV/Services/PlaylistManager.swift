import Foundation
import Security
import Combine

private struct PlaylistState: Codable {
    var accountID = UUID().uuidString.lowercased()
    var rules = PlaylistRules()
    var hasSynced = false
}

private struct PlaylistDisk {
    let scope: String
    private var url: URL {
        get throws {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
                .appendingPathComponent("StreamOneTV/Playlists", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent(scope + ".json")
        }
    }
    func load() -> PlaylistState {
        guard let file = try? url, let data = try? Data(contentsOf: file),
              let state = try? JSONDecoder().decode(PlaylistState.self, from: data),
              UUID(uuidString: state.accountID) != nil, state.rules.validated() else { return PlaylistState() }
        return state
    }
    func save(_ state: PlaylistState) throws {
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }
}

private struct PlaylistKeychain {
    let scope: String
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.streamone.tv.playlist-pairing",
         kSecAttrAccount as String: scope]
    }
    func load() -> PlaylistPairing? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PlaylistPairing.self, from: data)
    }
    func save(_ pairing: PlaylistPairing) throws {
        let data = try JSONEncoder().encode(pairing)
        let attrs: [String: Any] = [kSecValueData as String: data,
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw CredentialStoreError.unavailable }
        var q = query
        attrs.forEach { q[$0.key] = $0.value }
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw CredentialStoreError.unavailable }
    }
    func delete() { SecItemDelete(query as CFDictionary) }
}

extension Notification.Name {
    static let streamOnePlaylistChanged = Notification.Name("StreamOneTV.playlist.changed")
}

@MainActor
final class PlaylistManager: ObservableObject {
    @Published private(set) var rules: PlaylistRules
    @Published private(set) var revision = 0
    @Published private(set) var connected = false
    @Published private(set) var status = "Remote management is disabled."
    @Published private(set) var fingerprint: String?
    @Published private(set) var pendingCode: String?
    @Published private(set) var devices: [PlaylistDevice] = []
    @Published private(set) var lastSync: Date?
    @Published private(set) var syncSeconds: Double?
    @Published private(set) var timings: [String: String] = [:]
    private let scope: String
    private let base: any XtreamServicing
    private let disk: PlaylistDisk
    private let keychain: PlaylistKeychain
    private var state: PlaylistState
    private var pairing: PlaylistPairing?
    private var pending: (String, URL, String)?
    private var loop: Task<Void, Never>?
    private var active = false
    private var sendCatalog = true
    private var sendInitial = true
    private var lastCatalogDate: Date?

    init(service: any XtreamServicing, initialRules: PlaylistRules? = nil) {
        base = service
        scope = service.accountScope
        disk = PlaylistDisk(scope: service.accountScope)
        keychain = PlaylistKeychain(scope: service.accountScope)
        var loaded = PlaylistDisk(scope: service.accountScope).load()
        if let initialRules { loaded.rules = initialRules }
        state = loaded
        rules = loaded.rules
        pairing = PlaylistKeychain(scope: service.accountScope).load()
        connected = pairing != nil
        if pairing != nil { status = "Paired. Waiting to synchronize." }
        lastSync = UserDefaults.standard.object(forKey: "StreamOneTV.playlist.lastSync." + service.accountScope) as? Date
    }

    var address: String? { pairing?.address }
    var remoteEnabled: Bool { pairing != nil }

    func setActive(_ value: Bool) {
        active = value
        loop?.cancel()
        loop = nil
        guard value else { return }
        loop = Task { [weak self] in
            while let self, !Task.isCancelled, self.active {
                if self.pending != nil { await self.pollPairing() }
                else if self.pairing != nil { await self.synchronize() }
                do { try await Task.sleep(nanoseconds: self.pending != nil ? 3_000_000_000 : 20_000_000_000) }
                catch { return }
            }
        }
    }
    func stop() { setActive(false) }

    func probe(_ raw: String) async {
        fingerprint = nil
        pendingCode = nil
        pending = nil
        do {
            let url = try PlaylistSyncClient.localAddress(raw)
            fingerprint = try await PlaylistSyncClient(address: url, fingerprint: nil).probe()
            status = "Compare this fingerprint with the one shown on your PC."
        } catch { status = safeError(error) }
    }

    func requestPairing(_ raw: String) async {
        guard let pin = fingerprint else { return }
        do {
            let url = try PlaylistSyncClient.localAddress(raw)
            let result = try await PlaylistSyncClient(address: url, fingerprint: pin).start(account: state.accountID)
            pending = (result.pairingID, url, pin)
            pendingCode = result.code
            status = "Approve this code in the Windows browser."
            setActive(true)
        } catch { status = safeError(error) }
    }
    private func pollPairing() async {
        guard let (id, url, pin) = pending else { return }
        do {
            if let token = try await PlaylistSyncClient(address: url, fingerprint: pin).status(id) {
                let p = PlaylistPairing(address: url.absoluteString, fingerprint: pin, token: token)
                try keychain.save(p)
                pairing = p
                pending = nil
                pendingCode = nil
                connected = true
                sendCatalog = true
                sendInitial = true
                status = "Paired. Synchronizing."
            }
        } catch {
            status = safeError(error)
            if let e = error as? PlaylistConnectionError, case .response(404) = e {
                pending = nil; pendingCode = nil; fingerprint = nil
            }
        }
    }

    func disable() async {
        loop?.cancel()
        if let p = pairing, let url = try? PlaylistSyncClient.localAddress(p.address) {
            await PlaylistSyncClient(address: url, fingerprint: p.fingerprint).unpair(token: p.token)
        }
        keychain.delete()
        pairing = nil
        pending = nil
        pendingCode = nil
        fingerprint = nil
        connected = false
        devices = []
        status = "Remote management is disabled. Saved playlist rules remain on this Apple TV."
        if active { setActive(true) }
    }

    private func safeError(_ error: Error) -> String {
        if let e = error as? PlaylistConnectionError { return e.localizedDescription }
        if let e = error as? URLError, [.serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate,
                                       .serverCertificateHasUnknownRoot].contains(e.code) {
            return PlaylistConnectionError.trust.localizedDescription
        }
        return "Could not connect or save. Check the PC, local network and pairing, then try again."
    }

    private func safeID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
        }
    }
    private func safeName(_ name: String, fallback: String) -> String {
        guard !base.isSensitivePlaylistLabel(name), name.rangeOfCharacter(from: .controlCharacters) == nil else { return fallback }
        let result = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        return result.isEmpty ? fallback : result
    }
    private func catalogCategories() async throws -> [PlaylistSyncCategory] {
        var result: [PlaylistSyncCategory] = []
        for kind in PlaylistKind.allCases {
            let categories: [LiveCategory]
            switch kind {
            case .live: categories = try await base.fetchLiveCategories()
            case .movies: categories = try await base.fetchVODCategories()
            case .series: categories = try await base.fetchSeriesCategories()
            }
            result += categories.filter { safeID($0.id) }.map {
                PlaylistSyncCategory(kind: kind.rawValue, id: $0.id, name: safeName($0.name, fallback: "Category " + $0.id))
            }
        }
        return Array(result.prefix(10000))
    }
    private func catalog(_ key: String) async throws -> (String, String, [PlaylistSyncItem])? {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let kind = PlaylistKind(rawValue: parts[0]), safeID(parts[1]) else { return nil }
        let category = parts[1]
        func map<T: PlaylistEntry>(_ rows: [T]) -> [PlaylistSyncItem] {
            var seen = Set<String>()
            return rows.compactMap { row in
                guard safeID(row.id), seen.insert(row.id).inserted,
                      row.categoryID == nil || row.categoryID == category else { return nil }
                return PlaylistSyncItem(id: row.id, name: safeName(row.name, fallback: "Item " + row.id), categoryID: category)
            }
        }
        let items: [PlaylistSyncItem]
        switch kind {
        case .live: items = map(try await base.fetchLiveStreams(categoryID: category))
        case .movies: items = map(try await base.fetchVODMovies(categoryID: category))
        case .series: items = map(try await base.fetchSeries(categoryID: category))
        }
        guard items.count <= 150000 else { throw PlaylistConnectionError.invalid }
        return (kind.rawValue, category, items)
    }
    private func favorites() -> [String] {
        PlaylistKind.allCases.flatMap { kind in
            FavoritesStore(accountScope: scope, namespace: kind.rawValue).load().filter(safeID).map { kind.key($0) }
        }.sorted()
    }
    private func synchronize() async {
        guard let p = pairing, let url = try? PlaylistSyncClient.localAddress(p.address) else { return }
        let started = Date()
        do {
            let client = PlaylistSyncClient(address: url, fingerprint: p.fingerprint)
            let needsCatalog = sendCatalog || (lastCatalogDate.map { Date().timeIntervalSince($0) > 600 } ?? true)
            let categories = needsCatalog ? (try? await catalogCategories()) : nil
            let response = try await client.sync(account: state.accountID, pairing: p,
                version: sendInitial ? -1 : rules.version, categories: categories, catalog: nil,
                favorites: favorites(), initialRules: sendInitial && state.hasSynced ? rules : nil)
            guard !Task.isCancelled, pairing?.token == p.token else { return }
            if let next = response.0 {
                guard next.validated() else { throw PlaylistConnectionError.invalid }
                var updated = state
                updated.rules = next
                updated.hasSynced = true
                try disk.save(updated)
                let previous = rules
                state = updated
                rules = next
                if previous != next {
                    applyFavorites(previous: previous, next: next)
                    revision += 1
                    NotificationCenter.default.post(name: .streamOnePlaylistChanged, object: scope)
                }
            }
            devices = response.2
            sendInitial = false
            if categories != nil { sendCatalog = false; lastCatalogDate = Date() }
            var requests = response.1
            for _ in 0..<3 {
                guard let key = requests.first, let upload = try await catalog(key) else { break }
                let next = try await client.sync(account: state.accountID, pairing: p, version: rules.version,
                    categories: nil, catalog: upload, favorites: nil, initialRules: nil)
                requests = next.1
                if !requests.isEmpty { try await Task.sleep(nanoseconds: 1_000_000_000) }
            }
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: "StreamOneTV.playlist.lastSync." + scope)
            syncSeconds = Date().timeIntervalSince(started)
            connected = true
            status = "Synchronized."
        } catch {
            connected = false
            status = safeError(error)
        }
    }
    private func applyFavorites(previous: PlaylistRules, next: PlaylistRules) {
        for kind in PlaylistKind.allCases {
            let store = FavoritesStore(accountScope: scope, namespace: kind.rawValue)
            var ids = store.load()
            let prefix = kind.rawValue + ":"
            for (key, rule) in next.items where key.hasPrefix(prefix) && rule.favorite != previous.items[key]?.favorite {
                guard let favorite = rule.favorite else { continue }
                let id = String(key.dropFirst(prefix.count))
                if favorite { ids.insert(id) } else { ids.remove(id) }
            }
            store.save(ids)
        }
    }
    func refresh() {
        sendCatalog = true
        revision += 1
        NotificationCenter.default.post(name: .streamOnePlaylistChanged, object: scope)
        if active { setActive(true) }
    }
    func recordLoad(_ kind: PlaylistKind, seconds: Double, categorySeconds: Double) {
        timings[kind.rawValue] = String(format: "Load %.2fs · categories %.2fs", seconds, categorySeconds)
    }
}
