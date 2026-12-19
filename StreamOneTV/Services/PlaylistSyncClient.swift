import Foundation
import Security
import CryptoKit
import Network

struct PlaylistCompanion: Identifiable {
    let name: String
    let fingerprintHint: String
    let endpoint: NWEndpoint
    var id: NWEndpoint { endpoint }

    init?(endpoint: NWEndpoint) {
        guard case let .service(instance, _, _, _) = endpoint,
              let separator = instance.lastIndex(of: "-") else { return nil }
        let hint = instance[instance.index(after: separator)...].uppercased()
        guard hint.count == 16, hint.allSatisfy({ "0123456789ABCDEF".contains($0) }) else { return nil }
        self.name = String(instance[..<separator])
        self.fingerprintHint = hint
        self.endpoint = endpoint
    }

    func resolve() async throws -> URL {
        let connection = NWConnection(to: endpoint, using: .tcp)
        let queue = DispatchQueue(label: "streamnit.companion.resolve")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                // State changes and the deadline share a serial queue.
                var finished = false
                func complete(_ result: Result<URL, Error>) {
                    guard !finished else { return }
                    finished = true
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(with: result)
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard case let .hostPort(.ipv4(ip), port)? = connection.currentPath?.remoteEndpoint else {
                            complete(.failure(PlaylistConnectionError.address)); return
                        }
                        complete(Result { try PlaylistSyncClient.localAddress("https://\(ip):\(port.rawValue)", discovered: true) })
                    case .failed(let error): complete(.failure(error))
                    case .cancelled: complete(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 5) { complete(.failure(URLError(.timedOut))) }
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

struct PlaylistPairing: Codable {
    let address: String
    let fingerprint: String
    let token: String
    // Missing in pairings made by earlier versions.
    var accountID: String? = nil
}

struct PlaylistSyncCategory: Codable, Equatable {
    let kind: String
    let id: String
    let name: String
    var count: Int? = nil
}

struct PlaylistSyncItem: Codable {
    let id: String
    let name: String
    let categoryID: String?
}

struct PlaylistDevice: Codable, Identifiable {
    let id: String
    let name: String
    let lastSeen: String?
}

private struct SyncRequest: Encodable {
    let accountID: String
    let appliedVersion: Int
    var categories: [PlaylistSyncCategory]?
    var catalog: Catalog?
    var favorites: [String]?
    var initialRules: PlaylistRules?
    struct Catalog: Encodable {
        let kind: String
        let categoryID: String
        let items: [PlaylistSyncItem]
    }
}
private struct SyncResponse: Decodable {
    let rules: PlaylistRules?
    let requested: [String]
    let devices: [PlaylistDevice]
}
private struct SyncRejection: Decodable {
    let code: String
    let reason: String
    let requestID: String
    let accountID: String?
}
struct PlaylistPairStart: Decodable {
    let pairingID: String
    let code: String
}
private struct PairStatus: Decodable {
    let status: String
    let token: String?
}
private struct Hello: Decodable {
    let protocolVersion: Int
    let fingerprint: String
    enum CodingKeys: String, CodingKey { case protocolVersion = "protocol", fingerprint }
}

enum PlaylistConnectionError: Error, LocalizedError {
    case address, trust, response(Int), rejected(Int, String, String, String), otherLibrary(String), outdated, storage, invalid, expired
    var errorDescription: String? {
        switch self {
        case .address: return "Enter the HTTPS address shown on your PC, using its local IPv4 address and port 18766."
        case .trust: return "The PC certificate changed or could not be verified. Check the fingerprint and pair again."
        case .response(let code):
            if code == 401 { return "This pairing was revoked or expired. Pair again." }
            if code == 429 { return "Too many attempts. Wait a few minutes and try again." }
            return "The PC returned an error (\(code))."
        case .rejected(let status, let code, let reason, let requestID):
            return "Sync /v1/sync HTTP \(status): \(reason) [\(code), request \(requestID)]"
        case .otherLibrary: return "This pairing belongs to another library. Choose Forget Computer and pair again."
        case .outdated: return "The Playlist Manager on your PC is out of date. Open the latest version, then press Sync Now."
        case .storage: return "The playlist could not be saved on this \(StreamDevice.name)."
        case .invalid: return "The PC returned an invalid response."
        case .expired: return "The pairing request expired. Start a new request."
        }
    }
}

// A probe never carries secrets. Subsequent requests require the exact certificate
// fingerprint the user compared with the PC. Redirects are never followed.
private final class PlaylistTrustDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let expected: String?
    private let lock = NSLock()
    private var captured: String?
    init(expected: String?) { self.expected = expected }
    var fingerprint: String? {
        lock.lock(); defer { lock.unlock() }
        return captured
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let cert = SecTrustGetCertificateAtIndex(trust, 0) else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(cert) as Data)
            .map { String(format: "%02X", $0) }.joined()
        guard expected == nil || expected == digest else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        lock.lock(); captured = digest; lock.unlock()
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class PlaylistSyncClient {
    let address: URL
    private let delegate: PlaylistTrustDelegate
    private let session: URLSession

    static func localAddress(_ raw: String, discovered: Bool = false) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: trimmed), c.scheme?.lowercased() == "https",
              let host = c.host, let port = c.port, (discovered ? (1024...65535).contains(port) : port == 18766),
              c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, c.path.isEmpty || c.path == "/" else {
            throw PlaylistConnectionError.address
        }
        let p = host.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 4, let a = Int(p[0]), let b = Int(p[1]),
              p.allSatisfy({ s in Int(s).map { (0...255).contains($0) && String($0) == s } ?? false }),
              a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) ||
                (a == 192 && b == 168) || (a == 169 && b == 254) else {
            throw PlaylistConnectionError.address
        }
        return URL(string: "https://" + host + ":" + String(port))!
    }

    init(address: URL, fingerprint: String?) {
        self.address = address
        let d = PlaylistTrustDelegate(expected: fingerprint)
        delegate = d
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.urlCache = nil
        config.httpCookieStorage = nil
        session = URLSession(configuration: config, delegate: d, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private func request<R: Decodable>(_ path: String, body: Data? = nil, token: String? = nil,
                                       as type: R.Type) async throws -> R {
        var req = URLRequest(url: address.appendingPathComponent(path))
        req.httpMethod = body == nil ? "GET" : "POST"
        req.httpBody = body
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw PlaylistConnectionError.invalid }
        guard (200..<300).contains(http.statusCode) else {
            if path == "v1/sync" {
                guard let rejection = try? JSONDecoder().decode(SyncRejection.self, from: data) else {
                    throw http.statusCode == 400 ? PlaylistConnectionError.outdated : .response(http.statusCode)
                }
                if rejection.code == "account_mismatch" {
                    throw rejection.accountID.map { PlaylistConnectionError.otherLibrary($0) } ?? .outdated
                }
                throw PlaylistConnectionError.rejected(http.statusCode, rejection.code,
                    rejection.reason, rejection.requestID)
            }
            throw PlaylistConnectionError.response(http.statusCode)
        }
        guard data.count <= 32 * 1024 * 1024 else { throw PlaylistConnectionError.invalid }
        return try JSONDecoder().decode(R.self, from: data)
    }

    func probe() async throws -> String {
        let hello = try await request("v1/hello", as: Hello.self)
        guard hello.protocolVersion == 1, let fingerprint = delegate.fingerprint,
              fingerprint == hello.fingerprint else { throw PlaylistConnectionError.trust }
        return fingerprint
    }
    func start(account: String) async throws -> PlaylistPairStart {
        let body = try JSONEncoder().encode(["accountID": account, "deviceName": StreamDevice.name])
        return try await request("v1/pair/start", body: body, as: PlaylistPairStart.self)
    }
    func status(_ id: String) async throws -> String? {
        let body = try JSONEncoder().encode(["pairingID": id])
        let status = try await request("v1/pair/status", body: body, as: PairStatus.self)
        return status.token
    }
    func sync(account: String, pairing: PlaylistPairing, version: Int, categories: [PlaylistSyncCategory]?,
              catalog: (String, String, [PlaylistSyncItem])?, favorites: [String]?,
              initialRules: PlaylistRules?) async throws -> (PlaylistRules?, [String], [PlaylistDevice]) {
        let upload = catalog.map { SyncRequest.Catalog(kind: $0.0, categoryID: $0.1, items: $0.2) }
        let body = try JSONEncoder().encode(SyncRequest(accountID: account, appliedVersion: version,
            categories: categories, catalog: upload, favorites: favorites, initialRules: initialRules))
        let response = try await request("v1/sync", body: body, token: pairing.token, as: SyncResponse.self)
        return (response.rules, response.requested, response.devices)
    }
    func unpair(token: String) async {
        var req = URLRequest(url: address.appendingPathComponent("v1/unpair"))
        req.httpMethod = "POST"
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }
}
