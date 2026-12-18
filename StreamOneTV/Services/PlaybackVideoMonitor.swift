import AVFoundation
import Foundation

enum PlaybackTrackLayout: String {
    case unknown = "Unavailable"
    case audioOnly = "Audio only"
    case video = "Video track present"
}

enum PlaybackVideoReadiness: String {
    case waiting = "Waiting for video evidence"
    case ready = "Video output ready"
    case nativeLayerReady = "Native layer ready · frame sample unverified"
    case audioOnly = "Confirmed audio-only stream"
    case missing = "Video output never became ready"
    case notDecoded = "Video track present, no decoded video observed"
    case notPresented = "Video decoded, no picture presented"
    case unconfirmed = "Track layout and video output could not be verified"

    var canPlay: Bool { self == .ready || self == .nativeLayerReady || self == .audioOnly }
}

struct PlaybackVideoMonitor {
    private(set) var layout: PlaybackTrackLayout = .unknown
    private var advancingWithoutOutput: TimeInterval = 0

    // Count advancing playback, excluding pauses, stalls and large seeks.
    mutating func observe(advance: TimeInterval, layout observed: PlaybackTrackLayout,
                          presenting: Bool) -> PlaybackVideoReadiness {
        if presenting || observed == .video {
            layout = .video
        } else if layout != .video, observed == .audioOnly {
            layout = .audioOnly
        }
        if presenting {
            advancingWithoutOutput = 0
            return .ready
        }
        advancingWithoutOutput += min(max(advance, 0), 0.75)
        if layout == .audioOnly, advancingWithoutOutput >= 3 { return .audioOnly }
        return .waiting
    }

    var shouldProbeDecoder: Bool { advancingWithoutOutput >= 3 && layout != .audioOnly }
    var timedOut: Bool { advancingWithoutOutput >= 12 && layout != .audioOnly }
    var nativeOutputTimedOut: Bool { advancingWithoutOutput >= 18 && layout != .audioOnly }
    // Only for live TV with proof that the decoder, and not the video layer, sends nothing.
    var nativeDecoderTimedOut: Bool { advancingWithoutOutput >= 5 && layout == .video }

    func failure(decoded: Bool?) -> PlaybackVideoReadiness {
        if decoded == true { return .notPresented }
        if layout != .video { return .unconfirmed }
        return decoded == false ? .notDecoded : .missing
    }
}

struct PlaybackVideoDiagnostics: Equatable {
    var layout: PlaybackTrackLayout = .unknown
    var readiness: PlaybackVideoReadiness = .waiting
    var videoCodec: String?
    var audioCodec: String?
    var resolution: String?
    var frameRate: Double?
    var profile: String?
    var bitDepth: Int?
    var hdr: String?
    var pixelFormat: String?
    var outputAvailable: Bool?
    var decoded: Int?
    var displayed: Int?
    var dropped: Int?

    static func fourCC(_ code: UInt32, littleEndian: Bool = false) -> String? {
        let shifts = littleEndian ? [0, 8, 16, 24] : [24, 16, 8, 0]
        let bytes = shifts.map { UInt8(truncatingIfNeeded: code >> $0) }
        guard bytes.allSatisfy({ (32...126).contains($0) }) else { return nil }
        let raw = String(decoding: bytes, as: UTF8.self)
        switch raw {
        case "hvc1", "hev1", "hevc": return "HEVC (\(raw))"
        case "dvh1", "dvhe": return "Dolby Vision HEVC (\(raw))"
        case "avc1", "avc3", "h264": return "H.264 (\(raw))"
        case "mp4a", "aac ": return "AAC (\(raw.trimmingCharacters(in: .whitespaces)))"
        default: return raw
        }
    }

    mutating func applyVideoDescription(_ description: CMFormatDescription) {
        let code = CMFormatDescriptionGetMediaSubType(description)
        videoCodec = Self.fourCC(code)
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        if dimensions.width > 0, dimensions.height > 0 {
            resolution = "\(dimensions.width) × \(dimensions.height)"
        }
        let transfer = CMFormatDescriptionGetExtension(
            description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        if code == 0x64766831 || code == 0x64766865 {
            hdr = "Dolby Vision"
        } else if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
            hdr = "HLG"
        } else if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
            hdr = "PQ (HDR transfer)"
        }
        // ISO HEVC configuration record. Only interpret fields when the atom is present.
        let atoms = CMFormatDescriptionGetExtension(
            description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Data]
        if let configuration = atoms?["hvcC"], configuration.count >= 23 {
            let bytes = Array(configuration.prefix(23))
            guard bytes[0] == 1 else { return }
            switch bytes[1] & 0x1f {
            case 1: profile = "HEVC Main"
            case 2: profile = "HEVC Main 10"
            default: break
            }
            bitDepth = 8 + Int(bytes[17] & 7)
        }
    }
}
