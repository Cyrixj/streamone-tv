import AVFoundation
import SwiftUI
import UIKit

/// How the picture fits the screen.
enum VideoPicture: String, CaseIterable {
    case original, fill, stretch, wide, classic

    var title: String {
        switch self {
        case .original: return "Original"
        case .fill: return "Zoom to fill"
        case .stretch: return "Stretch"
        case .wide: return "16:9"
        case .classic: return "4:3"
        }
    }

    /// The shape the picture is forced into, for channels that are sent in a wrong one.
    var ratio: CGSize? {
        switch self {
        case .wide: return CGSize(width: 16, height: 9)
        case .classic: return CGSize(width: 4, height: 3)
        default: return nil
        }
    }
}

final class StreamPlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct StreamPlayerSurface: UIViewRepresentable {
    let engine: AVPlayerPlaybackEngine
    func makeUIView(context: Context) -> StreamPlayerLayerView {
        let view = StreamPlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        engine.attachVideoLayer(view.playerLayer)
        return view
    }
    func updateUIView(_ view: StreamPlayerLayerView, context: Context) { engine.attachVideoLayer(view.playerLayer) }
    static func dismantleUIView(_ view: StreamPlayerLayerView, coordinator: ()) { view.playerLayer.player = nil }
}

// Each VLC or Metal engine owns its view. SwiftUI keeps this container when one engine replaces
// another, so the container has to swap the hosted view itself.
final class VLCContainerView: UIView {
    private weak var hosted: UIView?

    func host(_ video: UIView) {
        // A view this container already showed may have moved to a newer one. Leave it there.
        if hosted === video, video.superview != nil { return }
        if hosted !== video, hosted?.superview === self { hosted?.removeFromSuperview() }
        hosted = video
        video.frame = bounds
        video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(video)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let hosted, hosted.superview === self, hosted.frame != bounds { hosted.frame = bounds }
    }
}

struct HostedVideoSurface: UIViewRepresentable {
    let video: UIView

    func makeUIView(context: Context) -> VLCContainerView {
        let container = VLCContainerView()
        container.clipsToBounds = true
        container.backgroundColor = .black
        container.host(video)
        return container
    }

    func updateUIView(_ container: VLCContainerView, context: Context) { container.host(video) }
}
