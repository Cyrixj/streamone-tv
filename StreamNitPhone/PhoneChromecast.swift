import Foundation
import Network

/// Lets a Chromecast play a stream address itself, with its own media player, as other casting apps do.
/// This speaks Google's Cast protocol: TLS, small protobuf frames and JSON messages.
@MainActor
final class PhoneChromecast: RemotePlayer {
    let name: String
    private(set) var state: PlaybackState = .idle { didSet { if state != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    /// The Chromecast could not play the stream. The phone can then try to send the picture itself.
    var onFailure: ((String) -> Void)?

    private let endpoint: NWEndpoint
    private var connection: NWConnection?
    private var buffer = Data()
    private var transport: String?
    private var session: String?
    private var mediaSession: Int?
    private var requestID = 0
    private var heartbeat: Timer?
    private var deadline: Timer?
    private var pending: [String: Any]?
    private var loadRequest = 0
    private var reported: (seconds: Double, duration: Double, at: Date)?
    private var closed = false

    private static let app = "CC1AD845"
    private static let base = "urn:x-cast:com.google.cast."
    private static let receiver = "receiver-0"

    init(name: String, endpoint: NWEndpoint) {
        self.name = name
        self.endpoint = endpoint
    }

    var position: (seconds: Double, duration: Double)? {
        guard let reported, reported.duration > 0 else { return nil }
        let elapsed = state == .playing ? Date().timeIntervalSince(reported.at) : 0
        return (min(reported.seconds + elapsed, reported.duration), reported.duration)
    }

    // MARK: Playback

    func load(_ url: URL, title: String, isLive: Bool, startAt seconds: Double) {
        let type: String
        switch PlaybackFormat(url: url) {
        case .hls: type = "application/x-mpegURL"
        case .matroska: type = url.pathExtension.lowercased() == "webm" ? "video/webm" : "video/x-matroska"
        case .transportStream: type = "video/mp2t"
        case .mp4, .other: type = "video/mp4"
        }
        // The address contains the login. It goes only to the Chromecast, which fetches the stream from the provider.
        pending = ["type": "LOAD", "autoplay": true, "currentTime": seconds,
                   "media": ["contentId": url.absoluteString, "contentUrl": url.absoluteString, "contentType": type,
                             "streamType": isLive ? "LIVE" : "BUFFERED",
                             "metadata": ["metadataType": 0, "title": title]]]
        mediaSession = nil
        reported = nil
        state = .preparing
        PhoneCast.log("Direct LOAD \(type)")
        connectIfNeeded()
        sendPendingLoad()
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(withTimeInterval: 40, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .preparing || self.state == .buffering else { return }
                self.fail("\(self.name) did not start the stream.")
            }
        }
    }

    func setPaused(_ paused: Bool) {
        media(["type": paused ? "PAUSE" : "PLAY"])
        if let position { reported = (position.seconds, position.duration, Date()) }
        state = paused ? .paused : .playing
    }

    func seek(to seconds: Double) {
        media(["type": "SEEK", "currentTime": seconds])
        if let reported { self.reported = (seconds, reported.duration, Date()) }
        onChange?()
    }

    /// Ends playback on the TV and the connection.
    func stop() {
        guard !closed else { return }
        closed = true
        deadline?.invalidate()
        heartbeat?.invalidate()
        if let session { send(to: Self.receiver, "receiver", ["type": "STOP", "sessionId": session]) }
        let connection = connection
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { connection?.cancel() }
        self.connection = nil
        onFailure = nil
        onChange = nil
    }

    private func fail(_ message: String) {
        guard !closed, !state.isTerminal else { return }
        PhoneCast.log("Direct failed: \(message)")
        deadline?.invalidate()
        state = .failed(message)
        onFailure?(message)
    }

    // MARK: Connection

    private func connectIfNeeded() {
        guard connection == nil, !closed else { return }
        let tls = NWProtocolTLS.Options()
        // Chromecasts present their own certificate, which no authority signs. Every sender accepts it.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, .main)
        heartbeat?.invalidate()
        let connection = NWConnection(to: endpoint, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready: self.connected()
                case .failed, .waiting:
                    self.disconnect()
                    self.fail("\(self.name) is not reachable.")
                default: break
                }
            }
        }
        self.connection = connection
        connection.start(queue: .main)
    }

    /// The next load connects again.
    private func disconnect() {
        heartbeat?.invalidate()
        connection?.cancel()
        connection = nil
        transport = nil
        session = nil
        mediaSession = nil
        buffer = Data()
    }

    private func connected() {
        PhoneCast.log("Direct connected")
        send(to: Self.receiver, "tp.connection", ["type": "CONNECT"])
        send(to: Self.receiver, "receiver", ["type": "LAUNCH", "appId": Self.app])
        heartbeat = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.send(to: Self.receiver, "tp.heartbeat", ["type": "PING"]) }
        }
        receive()
    }

    private func sendPendingLoad() {
        guard var load = pending, let transport, let session else { return }
        pending = nil
        load["sessionId"] = session
        loadRequest = nextRequest()
        load["requestId"] = loadRequest
        send(to: transport, "media", load, numbered: false)
    }

    private func media(_ message: [String: Any]) {
        guard let transport, let mediaSession else { return }
        var message = message
        message["mediaSessionId"] = mediaSession
        send(to: transport, "media", message)
    }

    private func nextRequest() -> Int {
        requestID += 1
        return requestID
    }

    private func send(to destination: String, _ namespace: String, _ payload: [String: Any], numbered: Bool = true) {
        guard let connection else { return }
        var payload = payload
        if numbered, payload["requestId"] == nil, !["PING", "PONG", "CONNECT", "CLOSE"].contains(payload["type"] as? String) {
            payload["requestId"] = nextRequest()
        }
        guard let json = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var message = Data()
        message.appendField(1, 0)
        message.appendField(2, Data("sender-0".utf8))
        message.appendField(3, Data(destination.utf8))
        message.appendField(4, Data((Self.base + namespace).utf8))
        message.appendField(5, 0)
        message.appendField(6, json)
        var frame = withUnsafeBytes(of: UInt32(message.count).bigEndian) { Data($0) }
        frame.append(message)
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                if let data { self.buffer.append(data); self.readFrames() }
                if complete || error != nil {
                    self.disconnect()
                    self.fail("\(self.name) closed the connection.")
                    return
                }
                self.receive()
            }
        }
    }

    private func readFrames() {
        while buffer.count >= 4 {
            let size = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard buffer.count >= 4 + size else { return }
            let frame = Data(buffer.dropFirst(4).prefix(size))
            buffer = Data(buffer.dropFirst(4 + size))
            let fields = Data.protobufFields(frame)
            guard let source = fields[2].map({ String(decoding: $0, as: UTF8.self) }),
                  let namespace = fields[4].map({ String(decoding: $0, as: UTF8.self) }),
                  let body = fields[6], let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { continue }
            handle(message, from: source, namespace: namespace)
        }
    }

    // MARK: Messages

    private func handle(_ message: [String: Any], from source: String, namespace: String) {
        let type = message["type"] as? String ?? ""
        switch (namespace.replacingOccurrences(of: Self.base, with: ""), type) {
        case ("tp.heartbeat", "PING"):
            send(to: source, "tp.heartbeat", ["type": "PONG"])
        case ("tp.connection", "CLOSE"):
            if source == transport { fail("\(name) stopped playing.") }
        case ("receiver", "RECEIVER_STATUS"):
            let status = message["status"] as? [String: Any]
            let apps = status?["applications"] as? [[String: Any]] ?? []
            guard let app = apps.first(where: { $0["appId"] as? String == Self.app }),
                  let transportID = app["transportId"] as? String else {
                // Someone started something else on the TV.
                if transport != nil { fail("\(name) stopped playing.") }
                return
            }
            session = app["sessionId"] as? String
            if transport != transportID {
                transport = transportID
                send(to: transportID, "tp.connection", ["type": "CONNECT"])
            }
            sendPendingLoad()
        case ("receiver", "LAUNCH_ERROR"):
            fail("\(name) could not open its player.")
        case ("media", "MEDIA_STATUS"):
            for status in message["status"] as? [[String: Any]] ?? [] { update(status, request: message["requestId"] as? Int) }
        case ("media", "LOAD_FAILED"), ("media", "LOAD_CANCELLED"), ("media", "INVALID_REQUEST"), ("media", "ERROR"):
            PhoneCast.log("Direct \(type) \(message["reason"] ?? "") \(message["detailedErrorCode"] ?? "")")
            if (message["requestId"] as? Int).map({ $0 == loadRequest || $0 == 0 }) ?? true { fail("\(name) could not play this stream.") }
        default:
            break
        }
    }

    private func update(_ status: [String: Any], request: Int?) {
        if let session = status["mediaSessionId"] as? Int { mediaSession = session }
        let duration = (status["media"] as? [String: Any])?["duration"] as? Double ?? reported?.duration ?? 0
        if let time = status["currentTime"] as? Double {
            reported = (time, duration.isFinite ? duration : 0, Date())
        }
        switch status["playerState"] as? String {
        case "PLAYING":
            deadline?.invalidate()
            state = .playing
        case "PAUSED": state = .paused
        case "BUFFERING": if state != .playing { state = .buffering }
        case "IDLE":
            switch status["idleReason"] as? String {
            case "ERROR": fail("\(name) could not play this stream.")
            case "FINISHED": state = .finished
            default: break
            }
        default: break
        }
        PhoneCast.log("Direct \(status["playerState"] ?? "") \(status["idleReason"] ?? "")")
        onChange?()
    }
}

private extension Data {
    mutating func appendVarint(_ value: Int) {
        var value = UInt64(value)
        while value > 127 {
            append(UInt8(value & 127) | 128)
            value >>= 7
        }
        append(UInt8(value))
    }

    mutating func appendField(_ number: Int, _ value: Int) {
        appendVarint(number << 3)
        appendVarint(value)
    }

    mutating func appendField(_ number: Int, _ value: Data) {
        appendVarint(number << 3 | 2)
        appendVarint(value.count)
        append(value)
    }

    /// Only the fields of the message that Chromecasts send: numbers and texts.
    static func protobufFields(_ data: Data) -> [Int: Data] {
        let bytes = [UInt8](data)
        var fields: [Int: Data] = [:]
        var index = 0
        func varint() -> Int? {
            var result = 0, shift = 0
            while index < bytes.count, shift < 64 {
                let byte = bytes[index]
                index += 1
                result |= Int(byte & 127) << shift
                if byte < 128 { return result }
                shift += 7
            }
            return nil
        }
        while index < bytes.count, let key = varint() {
            switch key & 7 {
            case 0: guard varint() != nil else { return fields }
            case 2:
                guard let size = varint(), size >= 0, index + size <= bytes.count else { return fields }
                fields[key >> 3] = Data(bytes[index..<index + size])
                index += size
            default: return fields
            }
        }
        return fields
    }
}
