import SwiftUI
import UIKit
import CoreText

enum StreamAppearance: String, CaseIterable, Identifiable {
    case midnight
    case warmDusk = "warmdusk"
    case deepOcean = "deepocean"
    static let storageKey = "StreamOneTV.appearance"
    static let defaultValue = Self.midnight.rawValue
    var id: String { rawValue }
    var title: String {
        switch self {
        case .midnight: return "Midnight"
        case .warmDusk: return "Warm Dusk"
        case .deepOcean: return "Deep Ocean"
        }
    }
    // Also covers choices saved by earlier versions, whose themes no longer exist.
    static func resolve(_ value: String?) -> Self { value.flatMap(Self.init(rawValue:)) ?? .midnight }
}

enum StreamDesign {
    static let muted = Color.white.opacity(0.68)
    static let spacing: CGFloat = 24
    static let radius: CGFloat = 18
}

struct StreamPalette: Equatable {
    // A soft light in the backdrop. Position and size are fractions of the screen.
    struct Glow: Equatable {
        let color: Color
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    let background: Color
    let surface: Color
    let raised: Color
    let accent: Color
    let wordmark: Color
    let highlight: Color
    let highlightStrength: Double
    let panel: [Color]
    let band: Color
    let glows: [Glow]

    static func make(_ appearance: StreamAppearance) -> Self {
        switch appearance {
        case .midnight:
            return Self(background: rgb(0x0C0C14), surface: rgb(0x1D1D27), raised: rgb(0x2E2E3F),
                        accent: rgb(0xCFCDE0), wordmark: rgb(0xB9B6CC), highlight: .white, highlightStrength: 0.26,
                        panel: [rgb(0x16161E, 0.66), rgb(0x08080E, 0.55)], band: rgb(0x9696DC, 0.22),
                        glows: glows(rgb(0x6062A0, 0.55), rgb(0x46568C, 0.50), rgb(0x7860A0, 0.42), rgb(0x343E64, 0.50)))
        case .warmDusk:
            return Self(background: rgb(0x1A1215), surface: rgb(0x2B2326), raised: rgb(0x46363A),
                        accent: rgb(0xEFDCC0), wordmark: rgb(0xE8CFA8), highlight: rgb(0xFFD096), highlightStrength: 0.42,
                        panel: [rgb(0x241A1A, 0.66), rgb(0x100B0B, 0.55)], band: rgb(0xFFC896, 0.20),
                        glows: glows(rgb(0xDE9660, 0.50), rgb(0xB4606C, 0.50), rgb(0x824854, 0.50), rgb(0xECBA7E, 0.28)))
        case .deepOcean:
            return Self(background: rgb(0x07131C), surface: rgb(0x0E2433), raised: rgb(0x1B4250),
                        accent: rgb(0xC3E7E7), wordmark: rgb(0xA8DCDC), highlight: rgb(0x8CE8E8), highlightStrength: 0.40,
                        panel: [rgb(0x081A24, 0.68), rgb(0x040E16, 0.56)], band: rgb(0x8CF0EB, 0.20),
                        glows: glows(rgb(0x2CA0AA, 0.55), rgb(0x2268B4, 0.50), rgb(0x40C4B8, 0.34), rgb(0x164080, 0.55)))
        }
    }

    private static func rgb(_ hex: UInt32, _ opacity: Double = 1) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    private static func glows(_ left: Color, _ right: Color, _ bottom: Color, _ corner: Color) -> [Glow] {
        [Glow(color: left, x: 0.18, y: 0.24, width: 0.66, height: 0.80),
         Glow(color: right, x: 0.79, y: 0.19, width: 0.62, height: 0.73),
         Glow(color: bottom, x: 0.61, y: 0.89, width: 0.66, height: 0.67),
         Glow(color: corner, x: 0.07, y: 0.90, width: 0.51, height: 0.62)]
    }
}

private struct StreamPaletteKey: EnvironmentKey {
    static let defaultValue = StreamPalette.make(.midnight)
}

extension EnvironmentValues {
    var streamPalette: StreamPalette {
        get { self[StreamPaletteKey.self] }
        set { self[StreamPaletteKey.self] = newValue }
    }
}

struct StreamBackdrop: View {
    @Environment(\.streamPalette) private var palette

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                palette.background
                ForEach(palette.glows.indices, id: \.self) { index in
                    let glow = palette.glows[index]
                    EllipticalGradient(colors: [glow.color, glow.color.opacity(0)], center: .center,
                                       startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .frame(width: size.width * glow.width, height: size.height * glow.height)
                        .position(x: size.width * glow.x, y: size.height * glow.y)
                }
                Ellipse()
                    .fill(LinearGradient(colors: [palette.band.opacity(0), palette.band, palette.band.opacity(0)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: size.width * 1.25, height: size.height / 3)
                    .blur(radius: 60)
                    .rotationEffect(.degrees(-12))
                    .position(x: size.width * 0.52, y: size.height * 0.52)
                Color.black.opacity(0.12)
            }
            .frame(width: size.width, height: size.height)
            .drawingGroup(opaque: true)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct StreamFocusStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 8 : 13)
            .background {
                StreamNitHighlight(radius: compact ? 14 : StreamDesign.radius, intensity: focused ? .focused : .idle)
            }
            .scaleEffect(focused && !reduceMotion ? 1.015 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

struct StreamNavigationStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StreamNitStyle.font(27, bold: focused || selected))
            .foregroundStyle(.white)
            .padding(.horizontal, 19).padding(.vertical, 10)
            .background {
                if focused || selected {
                    StreamNitHighlight(radius: 40, intensity: focused ? .focused : .selected)
                }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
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
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(StreamNitStyle.font(32, bold: true))
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(StreamDesign.muted) }
        }
    }
}

enum StreamNitStyle {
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

    private static var fonts: [String: Font] = [:]
    private static let fontLock = NSLock()

    // Every label asks for its font each time it is drawn, so keep them.
    static func font(_ size: CGFloat, bold: Bool = false) -> Font {
        let key = "\(size)-\(bold)"
        fontLock.lock()
        defer { fontLock.unlock() }
        if let font = fonts[key] { return font }
        let font = makeFont(size, bold: bold)
        fonts[key] = font
        return font
    }

    private static func makeFont(_ size: CGFloat, bold: Bool) -> Font {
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

/// A flat tint. Live glass and wide shadows looked almost the same over the soft backdrop, but the Apple TV
/// had to draw them again for every frame, also while tvOS shrinks the app to the Home Screen.
struct StreamNitPanel: View {
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat = 44
    var playback = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if reduceTransparency {
                shape.fill(palette.surface)
            } else {
                // Video behind a playback panel can be bright, so it needs a denser tint.
                if playback { shape.fill(palette.background.opacity(0.78)) }
                shape.fill(LinearGradient(colors: palette.panel, startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.11)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

struct StreamNitHighlight: View {
    @Environment(\.streamPalette) private var palette
    enum Intensity { case idle, selected, focused }
    let radius: CGFloat
    let intensity: Intensity

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let active = intensity != .idle
        let focused = intensity == .focused
        shape.fill(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom))
            .overlay { shape.fill(.white.opacity(focused ? 0.14 : 0)) }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(focused ? 0.85 : (active ? 0.45 : 0.12)),
                                                          .white.opacity(focused ? 0.45 : (active ? 0.22 : 0.05))],
                                                  startPoint: .top, endPoint: .bottom),
                                   lineWidth: focused ? 2 : 1)
            }
            .shadow(color: active ? .black.opacity(0.35) : .clear, radius: active ? 12 : 0, y: active ? 10 : 0)
            .allowsHitTesting(false)
    }

    private var stops: [Gradient.Stop] {
        guard intensity != .idle else {
            return [Gradient.Stop(color: .white.opacity(0.06), location: 0),
                    Gradient.Stop(color: .white.opacity(0.02), location: 1)]
        }
        let tint = palette.highlight
        let strength = palette.highlightStrength
        return [Gradient.Stop(color: tint.opacity(strength), location: 0),
                Gradient.Stop(color: tint.opacity(strength * 0.30), location: 0.45),
                Gradient.Stop(color: tint.opacity(strength * 0.19), location: 0.70),
                Gradient.Stop(color: tint.opacity(strength * 0.60), location: 1)]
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
    func streamNitPanel() -> some View {
        padding(24).background { StreamNitPanel() }
    }
}

struct StreamNitLogo: View {
    @Environment(\.streamPalette) private var palette
    var body: some View {
        HStack(spacing: 20) {
            Image(systemName: "play.fill")
                .font(.system(size: 38, weight: .semibold))
                .frame(width: 84, height: 84)
                .background {
                    let tile = RoundedRectangle(cornerRadius: 26, style: .continuous)
                    tile.fill(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.08)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay {
                            tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.24)],
                                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        }
                }
                .accessibilityHidden(true)
            (Text("Stream").foregroundColor(.white) + Text("Nit").foregroundColor(palette.wordmark))
                .font(StreamNitStyle.font(46, bold: true))
                .tracking(-0.5)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 7, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("StreamNit")
    }
}

func providerAddedDate(_ value: String?) -> Date? {
    guard let value, let seconds = Double(value), seconds > 0, seconds.isFinite else { return nil }
    return Date(timeIntervalSince1970: seconds)
}
