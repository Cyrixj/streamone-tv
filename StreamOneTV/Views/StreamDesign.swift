import SwiftUI
import UIKit
import CoreText

enum StreamAppearance: String, CaseIterable, Identifiable {
    case streamNit = "streamnit"
    case cinematic, adaptive
    static let storageKey = "StreamOneTV.appearance"
    static let defaultValue = Self.streamNit.rawValue
    var id: String { rawValue }
    var title: String {
        switch self {
        case .streamNit: return "StreamNit"
        case .cinematic: return "Cinematic Glass"
        case .adaptive: return "Adaptive Glass"
        }
    }
    static func resolve(_ value: String?) -> Self { value.flatMap(Self.init(rawValue:)) ?? .streamNit }
}

struct StreamRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }
    var color: Color { Color(red: red, green: green, blue: blue) }
    func mixed(with other: Self, amount: Double) -> Self {
        let a = min(1, max(0, amount))
        return Self(red + (other.red - red) * a, green + (other.green - green) * a, blue + (other.blue - blue) * a)
    }
}

struct StreamArtworkSelection: Equatable {
    let url: URL?
    let appearance: String
    var adaptive: Bool { StreamAppearance.resolve(appearance) == .adaptive }
}

enum StreamDesign {
    static let muted = Color.white.opacity(0.68)
    static let spacing: CGFloat = 24
    static let radius: CGFloat = 18
}

struct StreamPalette: Equatable {
    let background: Color
    let surface: Color
    let raised: Color
    let accent: Color
    let glow: Color
    var isStreamNit = false

    static func make(_ appearance: StreamAppearance, tint: StreamRGB? = nil) -> Self {
        switch appearance {
        case .streamNit:
            return Self(background: StreamRGB(0.055, 0.039, 0.141).color,
                        surface: StreamRGB(0.24, 0.17, 0.47).color,
                        raised: StreamRGB(0.33, 0.27, 0.58).color,
                        accent: StreamNitStyle.secondary,
                        glow: StreamRGB(0.65, 0.30, 0.92).color,
                        isStreamNit: true)
        case .cinematic:
            return Self(background: StreamRGB(0.09, 0.07, 0.11).color,
                        surface: StreamRGB(0.24, 0.16, 0.22).color,
                        raised: StreamRGB(0.32, 0.22, 0.29).color,
                        accent: StreamRGB(0.92, 0.84, 0.79).color,
                        glow: StreamRGB(0.49, 0.29, 0.24).color)
        case .adaptive:
            let base = StreamRGB(0.16, 0.23, 0.30)
            let sampled = tint.map { base.mixed(with: $0, amount: 0.32) } ?? base
            return Self(background: StreamRGB(0.063, 0.09, 0.12).color,
                        surface: sampled.color,
                        raised: sampled.mixed(with: StreamRGB(0.45, 0.56, 0.63), amount: 0.30).color,
                        accent: StreamRGB(0.85, 0.90, 0.93).color,
                        glow: sampled.mixed(with: StreamRGB(0.42, 0.54, 0.61), amount: 0.45).color)
        }
    }
}

private struct StreamPaletteKey: EnvironmentKey {
    static let defaultValue = StreamPalette.make(.streamNit)
}

extension EnvironmentValues {
    var streamPalette: StreamPalette {
        get { self[StreamPaletteKey.self] }
        set { self[StreamPaletteKey.self] = newValue }
    }
}

private actor ArtworkColorCache {
    static let shared = ArtworkColorCache()
    private var colors: [URL: StreamRGB] = [:]
    private var order: [URL] = []

    func color(for url: URL) async -> StreamRGB? {
        if let color = colors[url] { return color }
        guard let image = await ArtworkDiagnostics.image(for: url), !Task.isCancelled,
              let cgImage = image.cgImage else { return nil }
        let color = await Task.detached(priority: .utility) { Self.sample(cgImage) }.value
        guard let color, !Task.isCancelled else { return nil }
        if colors[url] == nil {
            colors[url] = color
            order.append(url)
            if order.count > 128 { colors.removeValue(forKey: order.removeFirst()) }
        }
        return color
    }

    private nonisolated static func sample(_ image: CGImage) -> StreamRGB? {
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 8, height: 8,
                bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        guard drawn else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, weight = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[i + 3]) / 255
            guard alpha > 0.4 else { continue }
            r += Double(pixels[i]) / 255; g += Double(pixels[i + 1]) / 255; b += Double(pixels[i + 2]) / 255
            weight += alpha
        }
        guard weight > 1 else { return nil }
        return StreamRGB(min(1, r / weight), min(1, g / weight), min(1, b / weight))
    }
}

@MainActor
final class StreamThemeArtwork: ObservableObject {
    @Published private(set) var tint: StreamRGB?
    private var generation = UUID()

    func clear() { generation = UUID(); tint = nil }

    func update(url: URL?, enabled: Bool) async {
        let request = UUID()
        generation = request
        guard enabled, let url else { tint = nil; return }
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        let result = await ArtworkColorCache.shared.color(for: url)
        guard !Task.isCancelled, generation == request else { return }
        tint = result
    }
}

struct StreamBackdrop: View {
    @Environment(\.streamPalette) private var palette
    var body: some View {
        Group {
            if palette.isStreamNit { StreamNitBackdrop() }
            else { glassBackdrop }
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }

    private var glassBackdrop: some View {
        ZStack {
            palette.background
            RadialGradient(colors: [palette.glow.opacity(0.63), palette.surface.opacity(0.55), .clear],
                           center: .topTrailing, startRadius: 20, endRadius: 920)
            LinearGradient(colors: [.clear, palette.background.opacity(0.87)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }
}

struct StreamGlassCapsule: View {
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder var body: some View {
        if reduceTransparency {
            Capsule().fill(palette.surface)
        } else if #available(tvOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
                .overlay { Capsule().fill(palette.surface.opacity(0.38)) }
        }
    }
}

struct StreamFocusStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 8 : 13)
            .background {
                let radius: CGFloat = compact ? 14 : StreamDesign.radius
                if palette.isStreamNit {
                    StreamNitHighlight(radius: radius, intensity: focused ? .focused : .idle)
                } else {
                    RoundedRectangle(cornerRadius: radius)
                        .fill(focused ? palette.accent.opacity(0.24) : palette.surface.opacity(0.72))
                        .overlay {
                            RoundedRectangle(cornerRadius: radius)
                                .strokeBorder(focused ? palette.accent.opacity(0.75) : Color.white.opacity(0.06),
                                              lineWidth: focused ? 2 : 1)
                        }
                }
            }
            .scaleEffect(focused && !reduceMotion ? 1.015 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

struct StreamNavigationStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(palette.isStreamNit ? StreamNitStyle.font(27, bold: focused || selected)
                 : .callout.weight(focused || selected ? .semibold : .medium))
            .foregroundStyle(palette.isStreamNit ? Color.white : (focused ? palette.background : (selected ? palette.accent : Color.white.opacity(0.78))))
            .padding(.horizontal, 19).padding(.vertical, 10)
            .background {
                if palette.isStreamNit && (focused || selected) {
                    StreamNitHighlight(radius: 40, intensity: focused ? .focused : .selected)
                } else if focused { Capsule().fill(palette.accent) }
                else if selected { Capsule().fill(Color.white.opacity(0.13)) }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

struct StreamSidebarStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background {
                if focused || selected { Capsule().fill(palette.accent.opacity(focused ? 0.27 : 0.14)) }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
    }
}

struct StreamToggleStyle: ToggleStyle {
    @Environment(\.streamPalette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer()
                Text(configuration.isOn ? "On" : "Off")
                    .foregroundStyle(configuration.isOn ? palette.accent : StreamDesign.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(StreamFocusStyle(compact: true))
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

struct StreamArtwork: View {
    let title: String
    let url: URL?
    var localData: Data? = nil
    var fill = true
    var body: some View {
        ChannelLogoImage(url: url, localData: localData, fill: fill, placeholderTitle: title)
            .clipped().accessibilityHidden(true)
    }
}

struct StreamSectionHeading: View {
    @Environment(\.streamPalette) private var palette
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(palette.isStreamNit ? StreamNitStyle.font(32, bold: true) : .title3.weight(.semibold))
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(StreamDesign.muted) }
        }
    }
}

enum StreamNitStyle {
    static let secondary = StreamRGB(226 / 255, 220 / 255, 245 / 255).color
    static let wordmarkAccent = StreamRGB(217 / 255, 205 / 255, 245 / 255).color

    private static let fontDescriptors: (semibold: CTFontDescriptor, bold: CTFontDescriptor)? = {
        guard let url = Bundle.main.url(forResource: "Quicksand", withExtension: "ttf"),
              let base = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else {
            return nil
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        var weightTag: Int32 = 0x77676874 // OpenType 'wght'
        guard let weightAxis = CFNumberCreate(nil, .sInt32Type, &weightTag) else { return nil }
        return (CTFontDescriptorCreateCopyWithVariation(base, weightAxis, 600),
                CTFontDescriptorCreateCopyWithVariation(base, weightAxis, 700))
    }()

    static func font(_ size: CGFloat, bold: Bool = false) -> Font {
        guard let fontDescriptors else {
            return .system(size: size, weight: bold ? .bold : .semibold, design: .rounded)
        }
        let descriptor = bold ? fontDescriptors.bold : fontDescriptors.semibold
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    static func isSeparator(_ name: String) -> Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.hasPrefix("######") && title.hasSuffix("######")
    }

    static func displayName(_ name: String) -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = title.prefix(2)
        guard prefix.count == 2, prefix.allSatisfy({ $0.isASCII && $0.isUppercase }),
              let delimiter = title.dropFirst(2).first, delimiter == ":" || delimiter == "|" else { return title }
        let cleaned = title.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? title : cleaned
    }
}

private struct StreamNitBackdrop: View {
    var body: some View {
        GeometryReader { geometry in
            Image("StreamNitBackground")
                .resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(1980.0 / 1920.0)
                .blur(radius: 5, opaque: true)
                .overlay { StreamRGB(14 / 255, 10 / 255, 36 / 255).color.opacity(0.30) }
                .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct StreamNitPanel: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat = 44
    var playback = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if reduceTransparency {
                shape.fill(StreamRGB(0.18, 0.13, 0.34).color)
            } else {
                if #available(tvOS 26.0, *) {
                    Color.clear.glassEffect(.clear, in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
                if !playback {
                    shape.fill(LinearGradient(colors: [
                        StreamRGB(0.24, 0.40, 1).color.opacity(0.12),
                        StreamRGB(0.59, 0.17, 0.96).color.opacity(0.20)
                    ], startPoint: .bottomLeading, endPoint: .topTrailing))
                }
                shape.fill(LinearGradient(colors: playback
                    ? [StreamRGB(62 / 255, 44 / 255, 120 / 255).color.opacity(0.86),
                       StreamRGB(30 / 255, 22 / 255, 70 / 255).color.opacity(0.82)]
                    : [.white.opacity(0.15), .white.opacity(0.04)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.20)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .shadow(color: .black.opacity(playback ? 0.45 : 0.25), radius: playback ? 35 : 25, y: playback ? 30 : 24)
        .allowsHitTesting(false)
    }
}

struct StreamNitHighlight: View {
    enum Intensity { case idle, selected, focused }
    let radius: CGFloat
    let intensity: Intensity

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let active = intensity != .idle
        shape.fill(LinearGradient(colors: active
            ? [.white.opacity(intensity == .focused ? 0.32 : 0.24), .white.opacity(0.13)]
            : [.white.opacity(0.06), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(active ? 0.58 : 0.12),
                                                          .white.opacity(active ? 0.22 : 0.05)],
                                                  startPoint: .top, endPoint: .bottom),
                                   lineWidth: intensity == .focused ? 2 : 1)
            }
            .shadow(color: .black.opacity(active ? 0.24 : 0), radius: 12, y: 10)
            .allowsHitTesting(false)
    }
}

struct StreamNitButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var radius: CGFloat = 30
    var selected = false
    var outline = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .background {
                if focused || selected {
                    StreamNitHighlight(radius: radius, intensity: focused ? .focused : .selected)
                }
            }
            .overlay {
                if outline && focused {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(.white.opacity(0.70), lineWidth: 4)
                        .allowsHitTesting(false)
                }
            }
            .opacity(configuration.isPressed ? 0.80 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
    }
}

extension View {
    func streamNitPanel(_ enabled: Bool) -> some View {
        padding(enabled ? 24 : 0)
            .background {
                if enabled { StreamNitPanel() }
            }
    }
}

struct StreamNitLogo: View {
    var body: some View {
        HStack(spacing: 20) {
            Image(systemName: "play.fill")
                .font(.system(size: 38, weight: .semibold))
                .frame(width: 84, height: 84)
                .background { StreamNitPanel(radius: 26) }
                .accessibilityHidden(true)
            (Text("Stream").foregroundColor(.white) + Text("Nit").foregroundColor(StreamNitStyle.wordmarkAccent))
                .font(StreamNitStyle.font(46, bold: true))
                .tracking(-0.5)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 7, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("StreamNit")
    }
}

struct StreamPoster: View {
    @Environment(\.streamPalette) private var palette
    let title: String
    let artwork: URL?
    var progress: Double? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottom) {
                StreamArtwork(title: title, url: artwork)
                    .frame(width: 172, height: 248)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                if let progress {
                    GeometryReader { geo in
                        Capsule().fill(palette.accent)
                            .frame(width: max(3, geo.size.width * min(1, max(0, progress))), height: 4)
                    }.frame(height: 4)
                }
            }
            Text(title).font(.callout.weight(.medium)).lineLimit(2).frame(width: 172, alignment: .leading)
        }
    }
}

func providerAddedDate(_ value: String?) -> Date? {
    guard let value, let seconds = Double(value), seconds > 0, seconds.isFinite else { return nil }
    return Date(timeIntervalSince1970: seconds)
}
