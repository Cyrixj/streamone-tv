import ImageIO
import SwiftUI
import UIKit

/// The drawn backgrounds. `scripts/draw-phone-scenes.py` makes the pictures in `Scenes`.
enum PhoneScene: String, CaseIterable, Identifiable {
    case aurora, neon, ring, pitch, colors, ferry, cabin, dunes, fog

    /// Empty while each page has its own one.
    static let storageKey = "StreamOneTV.phoneScene"
    /// On when Home, Movies and Series show the picture of the chosen film instead.
    static let filmPicturesKey = "StreamOneTV.phoneFilmPictures"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .aurora: return "Northern lights"
        case .neon: return "Neon city"
        case .ring: return "Ringed planet"
        case .pitch: return "Football"
        case .colors: return "Colours"
        case .ferry: return "Sunset"
        case .cabin: return "Snow cabin"
        case .dunes: return "Desert"
        case .fog: return "Pine forest"
        }
    }

    /// The light ones need more shade below white text.
    var extraShade: Double {
        switch self {
        case .fog: return 0.22
        case .dunes: return 0.16
        case .cabin: return 0.14
        case .ferry: return 0.06
        default: return 0
        }
    }

    /// Nil for the colors, which are drawn by the app and follow the theme.
    var file: URL? { self == .colors ? nil : Bundle.main.url(forResource: "scene-" + rawValue, withExtension: "jpg") }

    // MARK: Loading

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    /// Decoded away from the main thread, so opening a page does not stutter.
    func image(maximumPixelSize: Int = 2_560) async -> UIImage? {
        guard let file else { return nil }
        let key = "\(rawValue)-\(maximumPixelSize)" as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                           kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
        }.value
        if let image, let pixels = image.cgImage { Self.cache.setObject(image, forKey: key, cost: pixels.bytesPerRow * pixels.height) }
        return image
    }
}

/// The background of the whole app. It stays in place while pages change, and fades to the scene of the next one.
struct PhoneSceneLayer: View {
    @Environment(\.streamPalette) private var palette
    let scene: PhoneScene
    let shade: PhoneShade.Kind
    @State private var shown: (scene: PhoneScene, image: UIImage?)?

    var body: some View {
        Color.clear
            .overlay {
                ZStack {
                    palette.background
                    if let shown {
                        Group {
                            if let image = shown.image { PhoneFilledImage(image: image) } else { PhoneSceneColors() }
                        }
                        .id(shown.scene)
                        .transition(.opacity)
                    }
                    PhoneShade(kind: shade, scene: scene)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: scene) {
                guard shown?.scene != scene else { return }
                let image = await scene.image()
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: shown == nil ? 0.2 : 0.45)) { shown = (scene, image) }
            }
    }
}

/// A small one, for the choice in Settings.
struct PhoneSceneThumbnail: View {
    let scene: PhoneScene
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { PhoneFilledImage(image: image) } else if scene == .colors { PhoneSceneColors() } else { Color.white.opacity(0.08) }
        }
        .task { image = await scene.image(maximumPixelSize: 640) }
    }
}

/// Fills the place it gets without making it larger.
struct PhoneFilledImage: View {
    let image: UIImage
    var body: some View {
        Color.clear.overlay { Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }.clipped()
    }
}

/// Violet, pink and teal light, or the matching colors of another theme.
struct PhoneSceneColors: View {
    var theme: StreamAppearance?
    @AppStorage(StreamAppearance.storageKey) private var appearance = StreamAppearance.defaultValue

    var body: some View {
        let colors = Self.colors(theme ?? .resolve(appearance))
        ZStack {
            colors.base
            light(colors.first, x: 0.2, y: 0)
            light(colors.second, x: 1, y: 0.2)
            light(colors.third, x: 0.7, y: 1.1)
        }
    }

    private func light(_ color: Color, x: CGFloat, y: CGFloat) -> some View {
        EllipticalGradient(colors: [color, color.opacity(0)], center: UnitPoint(x: x, y: y), startRadiusFraction: 0, endRadiusFraction: 0.68)
    }

    private static func colors(_ theme: StreamAppearance) -> (base: Color, first: Color, second: Color, third: Color) {
        func rgb(_ value: UInt32, _ opacity: Double = 1) -> Color {
            Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255, opacity: opacity)
        }
        switch theme {
        case .midnight: return (rgb(0x120D2B), rgb(0x5B46C8, 0.80), rgb(0xC2458F, 0.63), rgb(0x1F8FA6, 0.66))
        case .warmDusk: return (rgb(0x24101A), rgb(0xD9733F, 0.72), rgb(0xB83F6B, 0.64), rgb(0xC98A2E, 0.52))
        case .deepOcean: return (rgb(0x061C2C), rgb(0x2277CF, 0.72), rgb(0x1FAE97, 0.60), rgb(0x4A58D6, 0.60))
        }
    }
}

/// Darkens a picture where the text is.
struct PhoneShade: View {
    enum Kind {
        /// A title at the left and cards at the bottom.
        case title
        /// The channel list at the left and the channel at the bottom right.
        case channels
        /// Text everywhere, such as in Settings.
        case page
        /// The TV guide, whose blocks are easy to read on the colors.
        case guide
    }

    @Environment(\.streamPalette) private var palette
    let kind: Kind
    /// Nil for the picture of a film.
    var scene: PhoneScene?

    var body: some View {
        ZStack {
            color(flat)
            switch kind {
            case .title:
                gradient([(0, 0.74), (0.38, 0.42), (0.68, 0)], from: .leading, to: .trailing)
                gradient([(0.02, 0.88), (0.30, 0.48), (0.58, 0)], from: .bottom, to: .top)
            case .channels:
                gradient([(0, 0.72), (0.44, 0.48), (0.62, 0)], from: .leading, to: .trailing)
                gradient([(0, 0.86), (0.32, 0.62), (0.58, 0)], from: .bottom, to: .top)
                gradient([(0.02, 0.44), (0.28, 0)], from: .top, to: .bottom)
            case .page, .guide:
                EmptyView()
            }
        }
        .animation(.easeInOut(duration: 0.35), value: kind)
    }

    private var flat: Double {
        let extra = scene?.extraShade ?? 0
        switch kind {
        case .title, .channels: return extra
        case .page: return scene == .colors ? 0.16 : 0.44 + extra
        case .guide: return scene == .colors ? 0 : 0.44 + extra
        }
    }

    private func color(_ opacity: Double) -> Color { palette.background.opacity(opacity) }

    private func gradient(_ stops: [(CGFloat, Double)], from: UnitPoint, to: UnitPoint) -> some View {
        LinearGradient(stops: stops.map { .init(color: color($0.1), location: $0.0) }, startPoint: from, endPoint: to).transition(.opacity)
    }
}
