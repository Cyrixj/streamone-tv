import Foundation
import Network
import Security
import Combine
import Darwin

actor PlaylistNetworkMetrics {
    static let shared = PlaylistNetworkMetrics()
    private var active = 0
    func begin() { active += 1 }
    func end() { active = max(0, active - 1) }
    func count() -> Int { active }
}

struct PlaylistState: Codable, Sendable {
    var accountID = UUID().uuidString.lowercased()
    var rules = PlaylistRules()
    var hasSynced = false
    var favoriteBaseline: [String: Bool]? = nil
}

// An Apple TV lets apps write only to Caches, which tvOS may empty, and to a small UserDefaults
// store. The simulator also accepts other folders, so a wrong location fails only on the device.
struct PlaylistDisk: Sendable {
    let scope: String
    var suite: String? = nil
    // tvOS allows about 500 KB of UserDefaults for the whole app.
    var defaultsLimit = 200_000
    private var defaults: UserDefaults { suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard }
    private var key: String { "StreamOneTV.playlist.state." + scope }
    var cacheFile: URL {
        FileManager.default.urls(for: Self.folder, in: .userDomainMask)[0]
            .appendingPathComponent("StreamOneTVPlaylists", isDirectory: true)
            .appendingPathComponent(scope + ".json")
    }
    #if os(tvOS)
    private static let folder = FileManager.SearchPathDirectory.cachesDirectory
    #else
    // The iPhone has permanent storage, and no PC that could send the rules again.
    private static let folder = FileManager.SearchPathDirectory.applicationSupportDirectory
    #endif
    func load() -> PlaylistState {
        let stored = defaults.data(forKey: key).flatMap { try? ($0 as NSData).decompressed(using: .lzfse) as Data }
        return decode(try? Data(contentsOf: cacheFile)) ?? decode(stored) ?? PlaylistState()
    }
    private func decode(_ data: Data?) -> PlaylistState? {
        guard let data, let state = try? JSONDecoder().decode(PlaylistState.self, from: data),
              UUID(uuidString: state.accountID) != nil, state.rules.validated() else { return nil }
        return state
    }
    func save(_ state: PlaylistState) throws {
        let data = try JSONEncoder().encode(state)
        let compressed = try (data as NSData).compressed(using: .lzfse) as Data
        if compressed.count <= defaultsLimit {
            defaults.set(compressed, forKey: key)
            try? FileManager.default.removeItem(at: cacheFile)
            return
        }
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: cacheFile, options: .atomic)
        // If tvOS empties Caches, the library keeps its identity and the PC sends the rules again.
        let identity = try JSONEncoder().encode(PlaylistState(accountID: state.accountID))
        defaults.set(try (identity as NSData).compressed(using: .lzfse) as Data, forKey: key)
    }
}

/// A channel, film or series as the provider names it.
struct PlaylistManagedItem: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let artwork: URL?
}

private struct PlaylistFavoriteChange: Sendable {
    let kind: PlaylistKind
    let id: String
    let favorite: Bool
}

private struct PlaylistMetadataSanitizer: @unchecked Sendable {
    let base: any XtreamServicing
    func id(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
        }
    }
    func name(_ name: String, fallback: String) -> String {
        guard !base.isSensitivePlaylistLabel(name), name.rangeOfCharacter(from: .controlCharacters) == nil else { return fallback }
        let result = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        return result.isEmpty ? fallback : result
    }
    func items<T: PlaylistEntry>(_ rows: [T], category: String) -> [PlaylistSyncItem] {
        var seen = Set<String>()
        return rows.compactMap { row in
            guard !Task.isCancelled, id(row.id), seen.insert(row.id).inserted,
                  row.categoryID == nil || row.categoryID == category else { return nil }
            return PlaylistSyncItem(id: row.id, name: name(row.name, fallback: "Item " + row.id), categoryID: category)
        }
    }
}

private struct PlaylistKeychain {
    let scope: String
    private var isInMemoryFixture: Bool {
        #if STREAMONE_UI_TESTING
        return scope == "ui-playlist-sync-fixture"
        #else
        return false
        #endif
    }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.streamone.tv.playlist-pairing",
         kSecAttrAccount as String: scope]
    }
    func load() -> PlaylistPairing? {
        if isInMemoryFixture { return nil }
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PlaylistPairing.self, from: data)
    }
    func save(_ pairing: PlaylistPairing) throws {
        // Unsigned simulator UI tests cannot rely on Keychain entitlements.
        if isInMemoryFixture { return }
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
    func delete() { if !isInMemoryFixture { SecItemDelete(query as CFDictionary) } }
}

extension Notification.Name {
    static let streamOnePlaylistChanged = Notification.Name("StreamOneTV.playlist.changed")
    static let streamOnePlaylistFavoritesChanged = Notification.Name("StreamOneTV.playlist.favoritesChanged")
    static let streamOnePlaylistPlaybackEnded = Notification.Name("StreamOneTV.playlist.playbackEnded")
}

@MainActor
enum PlaylistPlaybackGate {
    static var active = false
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
    @Published private(set) var lastAttempt: Date?
    @Published private(set) var receivedVersion: Int?
    @Published private(set) var companions: [PlaylistCompanion] = []
    @Published private(set) var discoveryStatus = "Discovery is off."
    @Published private(set) var syncSeconds: Double?
    @Published private(set) var timings: [String: String] = [:]
    @Published private(set) var libraryCounts: [String: String] = [:]
    @Published private(set) var diagnosticsSummary = "Diagnostics have not been sampled."
    @Published private(set) var epgEntries = 0
    let scope: String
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
    private var notificationPending = false
    private var favoritesPending = false
    private var synchronizing = false
    private var browser: NWBrowser?
    private var changedKinds: Set<PlaylistKind> = []
    private var kindRevisions: [PlaylistKind: Int] = [:]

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
        // The PC knows this library by the identity used when pairing.
        if let paired = pairing?.accountID, paired != state.accountID { state = PlaylistState(accountID: paired, rules: loaded.rules) }
        if pairing != nil { status = "Paired. Waiting to synchronize." }
        lastSync = UserDefaults.standard.object(forKey: "StreamOneTV.playlist.lastSync." + service.accountScope) as? Date
    }

    var address: String? { pairing?.address }
    var remoteEnabled: Bool { pairing != nil }
    var hasPendingLibraryRefresh: Bool { notificationPending }

    // The app switcher and Control Center cover the app only briefly, so they do not restart the synchronization.
    func setAppVisible(_ value: Bool) {
        if value != active { setActive(value) }
    }

    func setActive(_ value: Bool) {
        active = value
        loop?.cancel()
        loop = nil
        guard value else {
            stopDiscovery()
            connected = false
            if pairing != nil { status = "Paired. Synchronization paused." }
            return
        }
        if pairing != nil { startDiscovery() }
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

    func startDiscovery() {
        guard browser == nil else { return }
        let next = NWBrowser(for: .bonjour(type: "_streamnit._tcp", domain: "local."), using: .tcp)
        browser = next
        discoveryStatus = "Searching for computers…"
        next.browseResultsChangedHandler = { [weak self, weak next] results, _ in
            let found = results.compactMap { PlaylistCompanion(endpoint: $0.endpoint) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            Task { @MainActor in
                guard let self, let next, self.browser === next else { return }
                self.companions = found
                self.discoveryStatus = found.isEmpty ? "Searching for computers…" : "Computers found on this network."
            }
        }
        next.stateUpdateHandler = { [weak self, weak next] state in
            switch state {
            case .failed, .waiting:
                Task { @MainActor in
                    guard let self, let next, self.browser === next else { return }
                    self.companions = []
                    self.discoveryStatus = "Discovery is unavailable. Check local network access or use Advanced."
                }
            default: break
            }
        }
        next.start(queue: .main)
    }

    private func stopDiscovery() {
        browser?.cancel()
        browser = nil
        companions = []
        discoveryStatus = "Discovery is paused."
    }

    func restartDiscovery() {
        stopDiscovery()
        startDiscovery()
    }

    func selectCompanion(_ companion: PlaylistCompanion) async -> String? {
        do {
            let url = try await companion.resolve()
            await probe(url.absoluteString, discovered: true)
            return fingerprint == nil ? nil : url.absoluteString
        } catch {
            status = safeError(error)
            return nil
        }
    }

    func probe(_ raw: String, discovered: Bool = false) async {
        fingerprint = nil
        pendingCode = nil
        pending = nil
        do {
            let url = try PlaylistSyncClient.localAddress(raw, discovered: discovered)
            fingerprint = try await PlaylistSyncClient(address: url, fingerprint: nil).probe()
            status = "Compare this fingerprint with the one shown on your PC."
        } catch { status = safeError(error) }
    }

    func requestPairing(_ raw: String, discovered: Bool = false) async {
        guard let pin = fingerprint else { return }
        do {
            let url = try PlaylistSyncClient.localAddress(raw, discovered: discovered)
            try disk.save(state)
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
                let p = PlaylistPairing(address: url.absoluteString, fingerprint: pin, token: token, accountID: state.accountID)
                try keychain.save(p)
                pairing = p
                pending = nil
                pendingCode = nil
                connected = false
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
        if let p = pairing, let url = try? PlaylistSyncClient.localAddress(p.address, discovered: true) {
            await PlaylistSyncClient(address: url, fingerprint: p.fingerprint).unpair(token: p.token)
        }
        keychain.delete()
        pairing = nil
        pending = nil
        pendingCode = nil
        fingerprint = nil
        connected = false
        devices = []
        status = "Remote management is disabled. Saved playlist rules remain on this \(StreamDevice.name)."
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
        PlaylistMetadataSanitizer(base: base).id(id)
    }
    private func safeName(_ name: String, fallback: String) -> String {
        PlaylistMetadataSanitizer(base: base).name(name, fallback: fallback)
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
        let sanitizer = PlaylistMetadataSanitizer(base: base)
        let items: [PlaylistSyncItem]
        switch kind {
        case .live:
            let rows = try await base.fetchLiveStreams(categoryID: category)
            items = await Task.detached(priority: .utility) { sanitizer.items(rows, category: category) }.value
        case .movies:
            let rows = try await base.fetchVODMovies(categoryID: category)
            items = await Task.detached(priority: .utility) { sanitizer.items(rows, category: category) }.value
        case .series:
            let rows = try await base.fetchSeries(categoryID: category)
            items = await Task.detached(priority: .utility) { sanitizer.items(rows, category: category) }.value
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
        guard !synchronizing else { return }
        guard let p = pairing, var url = try? PlaylistSyncClient.localAddress(p.address, discovered: true) else { return }
        synchronizing = true
        defer { synchronizing = false }
        let started = Date()
        lastAttempt = started
        status = "Synchronizing."
        do {
            if !connected {
                for companion in companions.prefix(16) where p.fingerprint.hasPrefix(companion.fingerprintHint) {
                    guard let resolved = try? await companion.resolve(), resolved != url else { continue }
                    let candidate = PlaylistSyncClient(address: resolved, fingerprint: p.fingerprint)
                    if (try? await candidate.probe()) == p.fingerprint {
                        url = resolved
                        break
                    }
                }
            }
            guard !Task.isCancelled, pairing?.token == p.token else { return }
            let client = PlaylistSyncClient(address: url, fingerprint: p.fingerprint)
            let needsCatalog = sendCatalog || (lastCatalogDate.map { Date().timeIntervalSince($0) > 600 } ?? true)
            let response = try await requestRules(client, pairing: p)
            guard !Task.isCancelled, pairing?.token == p.token else { return }
            if let next = response.0 {
                receivedVersion = next.version
                let previous = rules
                let priorState = state
                let favoriteIDs = Dictionary(uniqueKeysWithValues: PlaylistKind.allCases.map {
                    ($0, FavoritesStore(accountScope: scope, namespace: $0.rawValue).load())
                })
                let disk = self.disk
                let (updated, sameLibrary, favoriteChanges) = try await Task.detached(priority: .utility) {
                    guard next.validated() else { throw PlaylistConnectionError.invalid }
                    let same = previous.hasSameLibrary(as: next)
                    var updated = priorState
                    updated.rules = next
                    updated.hasSynced = true
                    var baseline = updated.favoriteBaseline ?? [:]
                    var changes: [PlaylistFavoriteChange] = []
                    for key in Set(previous.items.keys).union(next.items.keys) {
                        let before = previous.items[key]?.favorite, after = next.items[key]?.favorite
                        guard before != after else { continue }
                        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
                        guard parts.count == 2, let kind = PlaylistKind(rawValue: parts[0]) else { continue }
                        if let after {
                            if before == nil { baseline[key] = favoriteIDs[kind]?.contains(parts[1]) ?? false }
                            changes.append(PlaylistFavoriteChange(kind: kind, id: parts[1], favorite: after))
                        } else if let original = baseline.removeValue(forKey: key) {
                            changes.append(PlaylistFavoriteChange(kind: kind, id: parts[1], favorite: original))
                        }
                    }
                    updated.favoriteBaseline = baseline
                    do { try disk.save(updated) } catch { throw PlaylistConnectionError.storage }
                    return (updated, same, changes)
                }.value
                state = updated
                rules = next
                let favoritesChanged = applyFavorites(favoriteChanges)
                if !sameLibrary {
                    revision += 1
                    if PlaylistPlaybackGate.active { notificationPending = true }
                    else { notifyLibraryChanged() }
                }
                if favoritesChanged {
                    if PlaylistPlaybackGate.active { favoritesPending = true }
                    else { notifyFavoritesChanged() }
                }
            }
            if url.absoluteString != p.address {
                let updatedPairing = PlaylistPairing(address: url.absoluteString, fingerprint: p.fingerprint, token: p.token,
                                                     accountID: pairing?.accountID)
                try keychain.save(updatedPairing)
                pairing = updatedPairing
            }
            devices = response.2
            sendInitial = false
            if needsCatalog, let categories = try? await catalogCategories() {
                do {
                    _ = try await client.sync(account: state.accountID, pairing: p, version: rules.version,
                        categories: categories, catalog: nil, favorites: nil, initialRules: nil)
                    sendCatalog = false
                    lastCatalogDate = Date()
                } catch {
                    sendCatalog = true
                    status = "Playlist rules saved. Catalog metadata upload failed: " + safeError(error)
                }
            }
            do {
                _ = try await client.sync(account: state.accountID, pairing: p, version: rules.version,
                    categories: nil, catalog: nil, favorites: favorites(), initialRules: nil)
            } catch {
                status = "Playlist rules saved. Favorites upload failed: " + safeError(error)
            }
            var requests = response.1
            for _ in 0..<3 {
                do {
                    guard let key = requests.first, let upload = try await catalog(key) else { break }
                    let next = try await client.sync(account: state.accountID, pairing: p, version: rules.version,
                        categories: nil, catalog: upload, favorites: nil, initialRules: nil)
                    requests = next.1
                } catch {
                    status = "Playlist rules saved. Catalog items upload failed: " + safeError(error)
                    break
                }
                if !requests.isEmpty { try await Task.sleep(nanoseconds: 1_000_000_000) }
            }
            guard !Task.isCancelled, pairing?.token == p.token else { return }
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: "StreamOneTV.playlist.lastSync." + scope)
            syncSeconds = Date().timeIntervalSince(started)
            connected = true
            if !status.contains("upload failed") {
                status = notificationPending ? "Configuration saved here. Library refresh pending." : "Synchronized."
            }
        } catch {
            guard !Task.isCancelled, pairing?.token == p.token else { return }
            connected = false
            status = safeError(error)
        }
    }

    private func requestRules(_ client: PlaylistSyncClient, pairing p: PlaylistPairing) async throws
        -> (PlaylistRules?, [String], [PlaylistDevice]) {
        func send() async throws -> (PlaylistRules?, [String], [PlaylistDevice]) {
            try await client.sync(account: state.accountID, pairing: p,
                version: sendInitial ? -1 : rules.version, categories: nil, catalog: nil,
                favorites: nil, initialRules: sendInitial && state.hasSynced ? rules : nil)
        }
        do { return try await send() }
        catch PlaylistConnectionError.otherLibrary(let library) {
            // Earlier versions could not save the identity used when pairing. The PC returns the one
            // that belongs to this pairing, so the TV can use it again and keep the saved playlist.
            guard !state.hasSynced || p.accountID == nil, UUID(uuidString: library) != nil,
                  !Task.isCancelled, pairing?.token == p.token else { throw PlaylistConnectionError.otherLibrary(library) }
            state.accountID = library
            do { try disk.save(state) } catch { throw PlaylistConnectionError.storage }
            let updated = PlaylistPairing(address: p.address, fingerprint: p.fingerprint, token: p.token, accountID: library)
            try keychain.save(updated)
            pairing = updated
            sendInitial = true
            return try await send()
        }
    }

    func syncNow() async {
        guard active, pairing != nil else { return }
        await synchronize()
    }
    private func notifyLibraryChanged() {
        notificationPending = false
        NotificationCenter.default.post(name: .streamOnePlaylistChanged, object: scope)
    }
    private func notifyFavoritesChanged() {
        favoritesPending = false
        NotificationCenter.default.post(name: .streamOnePlaylistFavoritesChanged, object: scope)
    }
    func playbackEnded() {
        if notificationPending { notifyLibraryChanged() }
        if favoritesPending { notifyFavoritesChanged() }
        if connected { status = "Synchronized." }
    }
    private func applyFavorites(_ changes: [PlaylistFavoriteChange]) -> Bool {
        var changed = false
        for kind in PlaylistKind.allCases {
            let store = FavoritesStore(accountScope: scope, namespace: kind.rawValue)
            var ids = store.load()
            let original = ids
            for change in changes where change.kind == kind {
                if change.favorite { ids.insert(change.id) } else { ids.remove(change.id) }
            }
            if ids != original { store.save(ids); changed = true }
        }
        return changed
    }
    // MARK: Changes made on this device

    /// The lists are read again only for the kinds that changed.
    func revision(for kind: PlaylistKind) -> Int { revision + (kindRevisions[kind] ?? 0) }

    /// Saves a change at once. `applyLocalChanges` then refreshes the lists.
    @discardableResult
    func change(_ kind: PlaylistKind, _ edit: (inout PlaylistRules) -> Void) -> Bool {
        var next = rules
        edit(&next)
        guard next != rules else { return true }
        next.version += 1
        var updated = state
        updated.rules = next
        guard next.validated(), (try? disk.save(updated)) != nil else { return false }
        state = updated
        rules = next
        changedKinds.insert(kind)
        return true
    }

    func applyLocalChanges() {
        guard !changedKinds.isEmpty else { return }
        let kinds = changedKinds
        changedKinds = []
        for kind in kinds { kindRevisions[kind, default: 0] += 1 }
        NotificationCenter.default.post(name: .streamOnePlaylistChanged, object: scope, userInfo: ["kinds": kinds])
    }

    /// Every group of the provider, also the hidden ones.
    func allCategories(_ kind: PlaylistKind) async throws -> [LiveCategory] {
        let rows: [LiveCategory]
        switch kind {
        case .live: rows = try await base.fetchLiveCategories()
        case .movies: rows = try await base.fetchVODCategories()
        case .series: rows = try await base.fetchSeriesCategories()
        }
        var seen = Set<String>()
        return rows.filter { safeID($0.id) && seen.insert($0.id).inserted }
    }

    func allItems(_ kind: PlaylistKind, category: String) async throws -> [PlaylistManagedItem] {
        let sanitizer = PlaylistMetadataSanitizer(base: base)
        func list<T: PlaylistEntry>(_ rows: [T], artwork: @escaping @Sendable (T) -> URL?) async -> [PlaylistManagedItem] {
            await Task.detached(priority: .userInitiated) {
                var seen = Set<String>()
                return rows.compactMap { row in
                    // Some providers ignore the requested group and send everything.
                    guard row.categoryID == nil || row.categoryID == category, sanitizer.id(row.id),
                          seen.insert(row.id).inserted else { return nil }
                    return PlaylistManagedItem(id: row.id, name: row.name, artwork: artwork(row))
                }
            }.value
        }
        switch kind {
        case .live: return await list(try await base.fetchLiveStreams(categoryID: category)) { $0.logoURL }
        case .movies: return await list(try await base.fetchVODMovies(categoryID: category)) { $0.posterURL }
        case .series: return await list(try await base.fetchSeries(categoryID: category)) { $0.posterURL }
        }
    }

    func refresh() {
        sendCatalog = true
        revision += 1
        notifyLibraryChanged()
        if active { setActive(true) }
    }
    func recordLoad(_ kind: PlaylistKind, seconds: Double, categorySeconds: Double, active: Int, total: Int?) {
        timings[kind.rawValue] = String(format: "Load %.2fs · categories %.2fs", seconds, categorySeconds)
        libraryCounts[kind.rawValue] = "Active " + String(active)
            + (total.map { " · provider \($0) · hidden \(max(0, $0 - active))" } ?? " · provider and hidden counts unavailable")
    }
    func recordIndex(_ kind: PlaylistKind, seconds: Double) {
        timings[kind.rawValue, default: ""] += String(format: " · index %.2fs", seconds)
    }
    func recordEPGEntries(_ count: Int) { epgEntries = count }
    func sampleDiagnostics() async {
        let art = await ArtworkDiagnostics.snapshot()
        let network = await PlaylistNetworkMetrics.shared.count()
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let memory = result == KERN_SUCCESS ? String(info.resident_size / 1024 / 1024) + " MB" : "unavailable"
        diagnosticsSummary = "Memory " + memory + " · image cache hits " + String(art.hits) +
            " · misses " + String(art.misses) + " · pending " + String(art.pending) +
            " · provider requests " + String(network)
    }
}
