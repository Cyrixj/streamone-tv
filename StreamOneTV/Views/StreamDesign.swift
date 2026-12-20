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
    // Text on the cream focus color.
    static let ink = Color(red: 0.106, green: 0.102, blue: 0.149)
    static let mutedInk = Color(red: 0.333, green: 0.325, blue: 0.420)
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
    let logo: [Color]
    /// The focused channel row and the focused button in the player bar.
    let cream: Color
    let bar: [Color]
    let glows: [Glow]

    static func make(_ appearance: StreamAppearance) -> Self {
        switch appearance {
        case .midnight:
            return Self(background: rgb(0x0C0C14), surface: rgb(0x1D1D27), raised: rgb(0x2E2E3F),
                        accent: rgb(0xCFCDE0), wordmark: rgb(0xB9B6CC), highlight: .white, highlightStrength: 0.26,
                        panel: [rgb(0x16161E, 0.66), rgb(0x08080E, 0.55)], band: rgb(0x9696DC, 0.22),
                        logo: [rgb(0x6D6B86), rgb(0x3A3950)], cream: rgb(0xF8F5EF),
                        bar: [rgb(0x181722, 0.90), rgb(0x0A0910, 0.88)],
                        glows: glows(rgb(0x6062A0, 0.55), rgb(0x46568C, 0.50), rgb(0x7860A0, 0.42), rgb(0x343E64, 0.50)))
        case .warmDusk:
            return Self(background: rgb(0x1A1215), surface: rgb(0x2B2326), raised: rgb(0x46363A),
                        accent: rgb(0xEFDCC0), wordmark: rgb(0xE8CFA8), highlight: rgb(0xFFD096), highlightStrength: 0.42,
                        panel: [rgb(0x241A1A, 0.66), rgb(0x100B0B, 0.55)], band: rgb(0xFFC896, 0.20),
                        logo: [rgb(0xA07860), rgb(0x553B36)], cream: rgb(0xFCF3E6),
                        bar: [rgb(0x281C1C, 0.90), rgb(0x110B0C, 0.88)],
                        glows: glows(rgb(0xDE9660, 0.50), rgb(0xB4606C, 0.50), rgb(0x824854, 0.50), rgb(0xECBA7E, 0.28)))
        case .deepOcean:
            return Self(background: rgb(0x07131C), surface: rgb(0x0E2433), raised: rgb(0x1B4250),
                        accent: rgb(0xC3E7E7), wordmark: rgb(0xA8DCDC), highlight: rgb(0x8CE8E8), highlightStrength: 0.40,
                        panel: [rgb(0x081A24, 0.68), rgb(0x040E16, 0.56)], band: rgb(0x8CF0EB, 0.20),
                        logo: [rgb(0x4F8F9C), rgb(0x1E4A5A)], cream: rgb(0xF0F8F6),
                        bar: [rgb(0x0A1E2A, 0.90), rgb(0x040E16, 0.88)],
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

    private static let tagWords: Set<String> = ["RAW", "GOLD", "PREMIUM", "VIP", "HD", "FHD", "UHD", "SD", "HEVC", "4K", "8K"]

    /// Separates the quality from the name: "RTK 1 GOLD RAW" becomes "RTK 1" and "GOLD RAW".
    static func nameAndTag(_ name: String, isCategory: Bool = false) -> (name: String, tag: String?) {
        var words = displayName(name).split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var tags: [String] = []
        while words.count > 1, let last = words.last?.uppercased(),
              tagWords.contains(last) || (isCategory && last == "KIDS") {
            tags.insert(last, at: 0)
            words.removeLast()
        }
        return (words.joined(separator: " "), tags.isEmpty ? nil : tags.joined(separator: " "))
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
                if playback { shape.fill(palette.background.opacity(0.86)) }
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
    var size: CGFloat = 84
    var body: some View {
        HStack(spacing: size * 20 / 84) {
            StreamNitLogoTile(size: size).frame(width: size, height: size).accessibilityHidden(true)
            (Text("Stream").foregroundColor(.white) + Text("Nit").foregroundColor(palette.wordmark))
                .font(StreamNitStyle.font(size * 46 / 84, bold: true))
                .tracking(-0.5)
                // The name never wraps, also next to other text or with larger system fonts.
                .lineLimit(1).fixedSize()
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("StreamNit")
    }
}

/// The logo's tile with a touch of liquid glass. It has no drawn outline, because a thin line around it looked
/// rough on the TV. Real glass is used only here: the tile is small, so it costs little to draw.
private struct StreamNitLogoTile: View {
    @Environment(\.streamPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 27 / 84, style: .continuous)
        ZStack {
            #if os(iOS)
            glass(shape)
            #else
            if #available(tvOS 26.0, *), !reduceTransparency {
                shape.fill(LinearGradient(colors: palette.logo.map { $0.opacity(0.55) }, startPoint: .top, endPoint: .bottom))
                    .glassEffect(.regular.tint(palette.logo[0].opacity(0.45)), in: shape)
            } else {
                shape.fill(LinearGradient(colors: palette.logo, startPoint: .top, endPoint: .bottom))
            }
            #endif
            // A soft reflection at the top and a faint light from below, as on a curved piece of glass.
            shape.fill(EllipticalGradient(colors: [.white.opacity(0.34), .white.opacity(0)], center: UnitPoint(x: 0.5, y: -0.12),
                                          startRadiusFraction: 0, endRadiusFraction: 0.62))
            shape.fill(EllipticalGradient(colors: [.white.opacity(0.14), .white.opacity(0)], center: UnitPoint(x: 0.5, y: 1.15),
                                          startRadiusFraction: 0, endRadiusFraction: 0.5))
            ZStack {
                StreamNitPlayShape().fill(.white)
                StreamNitPlayShape().stroke(.white, style: StrokeStyle(lineWidth: size * 9 / 84, lineJoin: .round))
            }
            // Without this, each of the two shapes casts its own shadow and one shows inside the triangle.
            .compositingGroup()
            .shadow(color: .black.opacity(0.22), radius: size * 5 / 84, y: size * 3 / 84)
        }
    }

    #if os(iOS)
    /// Clearer glass than on the TV, with light caught by its rim. The pixels of a phone are fine enough for that line.
    @ViewBuilder private func glass(_ shape: RoundedRectangle) -> some View {
        let fill = LinearGradient(colors: [palette.logo[0].opacity(0.62), palette.logo[1].opacity(0.34)], startPoint: .top, endPoint: .bottom)
        if #available(iOS 26.0, *), !reduceTransparency {
            shape.fill(fill).glassEffect(.clear.tint(palette.logo[0].opacity(0.3)), in: shape)
        } else {
            shape.fill(LinearGradient(colors: palette.logo, startPoint: .top, endPoint: .bottom))
        }
        shape.strokeBorder(.white.opacity(0.34), lineWidth: size * 5 / 84).blur(radius: size * 3 / 84).clipShape(shape)
        shape.strokeBorder(AngularGradient(stops: [.init(color: .white.opacity(0.12), location: 0), .init(color: .white.opacity(0.62), location: 0.13),
                                                   .init(color: .white.opacity(0.12), location: 0.32), .init(color: .white.opacity(0.95), location: 0.63),
                                                   .init(color: .white.opacity(0.12), location: 0.86), .init(color: .white.opacity(0.12), location: 1)],
                                           center: .center), lineWidth: max(1, size * 1.8 / 84))
    }
    #endif
}

/// The triangle of the logo, drawn in its 84 point tile. A thick stroke with round joins softens its corners.
private struct StreamNitPlayShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 35, y: 29.5))
        path.addLine(to: CGPoint(x: 56.5, y: 42))
        path.addLine(to: CGPoint(x: 35, y: 54.5))
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: rect.width / 84, y: rect.height / 84))
    }
}

/// The quality of a channel or category, such as "GOLD RAW".
struct StreamTag: View {
    let text: String?
    var size: CGFloat = 15
    var body: some View {
        if let text {
            Text(text).font(StreamNitStyle.font(size, bold: true)).tracking(2).opacity(0.8).lineLimit(1).fixedSize()
        }
    }
}

struct StreamClock: View {
    let size: CGFloat
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(context.date.formatted(date: .omitted, time: .shortened))
                .font(StreamNitStyle.font(size, bold: true)).monospacedDigit().lineLimit(1).fixedSize()
        }
    }
}

func providerAddedDate(_ value: String?) -> Date? {
    guard let value, let seconds = Double(value), seconds > 0, seconds.isFinite else { return nil }
    return Date(timeIntervalSince1970: seconds)
}
