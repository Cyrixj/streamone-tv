import CommonCrypto
import Foundation
import Network

extension Notification.Name {
    /// Closes what plays on the Apple TV, because an iPhone sent something else.
    static let streamOneHandoff = Notification.Name("StreamOneTV.handoff")
}

/// What the iPhone asks the Apple TV to play. It has no address and no login: the TV opens it with its own account.
struct HandoffRequest: Codable, Equatable, Sendable {
    /// "live", "movies" or "series", and the ID as in the saved progress, such as "movies:42".
    let kind: String
    let mediaID: String
    let parentID: String?
    let title: String
    let position: Double
    let duration: Double

    /// The ID at the provider. For an episode this is its series.
    var itemID: String { parentID ?? String(mediaID.drop { $0 != ":" }.dropFirst()) }
}

/// The connection between StreamNit on an iPhone or iPad and on an Apple TV in the same network. Both make the same
/// key from the provider login, so a device with another login cannot connect, and nobody else can read along.
enum TVHandoff {
    static let serviceType = "_streamnit-tv._tcp"
    enum Failure: Error { case notReachable, refused }

    /// Slow on purpose, because provider passwords can be short.
    static func key(username: String, password: String) async -> Data {
        await Task.detached(priority: .userInitiated) {
            let secret = Array("\(username)\n\(password)".utf8CString.dropLast())
            let salt = Array("StreamNit TV handoff 1".utf8)
            var key = [UInt8](repeating: 0, count: 32)
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, salt, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 300_000, &key, key.count)
            return Data(key)
        }.value
    }

    static func parameters(key: Data) -> NWParameters {
        let security = NWProtocolTLS.Options()
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("StreamNit".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(security.securityProtocolOptions, secret as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(security.securityProtocolOptions,
                                                    tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 6
        return NWParameters(tls: security, tcp: tcp)
    }

    /// Returns once the TV has accepted.
    static func send(_ request: HandoffRequest, to endpoint: NWEndpoint, key: Data) async throws {
        let connection = NWConnection(to: endpoint, using: parameters(key: key))
        let queue = DispatchQueue(label: "streamnit.handoff.send")
        let message = try JSONEncoder().encode(request) + Data([0x0A])
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                // Everything here runs on the queue.
                var finished = false
                func finish(_ result: Result<Void, Error>) {
                    guard !finished else { return }
                    finished = true
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(with: result)
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: message, completion: .contentProcessed { error in
                            if error != nil { finish(.failure(Failure.notReachable)) }
                        })
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 16) { data, _, _, _ in
                            finish(data?.first == UInt8(ascii: "+") ? .success(()) : .failure(Failure.refused))
                        }
                    // With another login the secure connection cannot be made.
                    case .waiting(let error), .failed(let error):
                        if case .tls = error { finish(.failure(Failure.refused)) }
                        else if case .failed = state { finish(.failure(Failure.notReachable)) }
                    case .cancelled: finish(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 8) { finish(.failure(Failure.notReachable)) }
            }
        } onCancel: { connection.cancel() }
    }
}

/// Waits on the Apple TV for something to play. It listens only while the app is open.
@MainActor
final class TVHandoffReceiver: ObservableObject {
    @Published private(set) var request: HandoffRequest?
    /// Another value each time, so the same film can be sent twice.
    @Published private(set) var count = 0
    private var listener: NWListener?
    private var key: Data?
    private let queue = DispatchQueue(label: "streamnit.handoff.receive")
    private(set) var port: NWEndpoint.Port?

    func start(key: Data, name: String?) {
        stop()
        self.key = key
        guard let listener = try? NWListener(using: TVHandoff.parameters(key: key)) else { return }
        self.listener = listener
        listener.service = NWListener.Service(name: name, type: TVHandoff.serviceType)
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            let port = listener?.port
            Task { @MainActor [weak self] in if case .ready = state { self?.port = port } }
        }
        listener.newConnectionHandler = { [weak self, queue] connection in
            connection.start(queue: queue)
            // A connection that says nothing must not stay open.
            queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
            Self.read(connection, Data()) { request in
                Task { @MainActor [weak self] in
                    guard let self, self.listener != nil else { return }
                    self.request = request
                    self.count += 1
                }
            }
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = nil
    }

    nonisolated private static func read(_ connection: NWConnection, _ received: Data, then: @escaping @Sendable (HandoffRequest) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, done, error in
            var all = received
            if let data { all.append(data) }
            if let end = all.firstIndex(of: 0x0A) {
                let request = try? JSONDecoder().decode(HandoffRequest.self, from: all[..<end])
                let known = request.map { ["live", "movies", "series"].contains($0.kind) && $0.mediaID.count < 200 } ?? false
                connection.send(content: Data((known ? "+" : "-").utf8), completion: .contentProcessed { _ in connection.cancel() })
                if known, let request { then(request) }
            } else if done || error != nil || all.count > 16_384 {
                connection.cancel()
            } else {
                read(connection, all, then: then)
            }
        }
    }
}
