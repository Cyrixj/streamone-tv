import CoreImage
import SwiftUI
import UIKit

/// What a page shows about one film or series next to its title.
struct PhoneFacts: Equatable {
    var backdrop: URL?
    var year: String?
    var genre: String?
    var rating: String?
    var runtime: String?
    var plot: String?

    init(backdrop: URL? = nil, date: String? = nil, genre: String? = nil, rating: String? = nil, runtime: String? = nil, plot: String? = nil) {
        self.backdrop = backdrop
        year = date.map { String($0.prefix(4)) }.flatMap { $0.count == 4 && Int($0) != nil ? $0 : nil }
        self.genre = genre.flatMap(Self.text)
        // Providers send "7.832", "0" or nothing.
        self.rating = rating.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }.flatMap { $0 > 0 && $0 <= 10 ? String(format: "%.1f", $0) : nil }
        self.runtime = runtime.flatMap(Self.text)
        self.plot = plot.flatMap(Self.text)
    }

    init(_ item: MediaLibraryItem) {
        self.init(date: item.releaseDate, genre: item.genre, rating: item.rating, runtime: item.runtime, plot: item.synopsis)
    }

    init(_ movie: VODMovie) {
        self.init(backdrop: movie.backdropURL, date: movie.releaseDate, genre: movie.genre, rating: movie.rating,
                  runtime: movie.runtimeDisplay, plot: movie.plot)
    }

    init(_ series: SeriesDetails) {
        self.init(backdrop: series.backdropURL, date: series.releaseDate, genre: series.genre, rating: series.rating, plot: series.plot)
    }

    /// The catalogue often knows something that the details leave out.
    func completed(by other: PhoneFacts?) -> PhoneFacts {
        guard let other else { return self }
        var facts = self
        facts.backdrop = facts.backdrop ?? other.backdrop
        facts.year = facts.year ?? other.year
        facts.genre = facts.genre ?? other.genre
        facts.rating = facts.rating ?? other.rating
        facts.runtime = facts.runtime ?? other.runtime
        facts.plot = facts.plot ?? other.plot
        return facts
    }

    private static func text(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Loads the wide picture and the facts of the film or series that is in front. Lists contain only posters.
@MainActor
final class PhoneDetails: ObservableObject {
    @Published private(set) var facts: [String: PhoneFacts] = [:]
    private var order: [String] = []
    private let service: any XtreamServicing

    init(service: any XtreamServicing) { self.service = service }

    static func key(_ kind: PlaylistKind, _ id: String) -> String { kind.rawValue + ":" + id }

    func load(_ kind: PlaylistKind, id: String) async {
        let key = Self.key(kind, id)
        guard kind != .live, facts[key] == nil else { return }
        // Someone who taps through the posters needs only the last one.
        do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
        let loaded: PhoneFacts?
        switch kind {
        case .movies: loaded = (try? await service.fetchVODDetails(movieID: id)).map(PhoneFacts.init)
        default: loaded = (try? await service.fetchSeriesDetails(seriesID: id)).map(PhoneFacts.init)
        }
        guard !Task.isCancelled else { return }
        // Without details the poster takes the place of the wide picture.
        facts[key] = loaded ?? PhoneFacts()
        order.append(key)
        if order.count > 80 { facts[order.removeFirst()] = nil }
    }
}

/// Providers often put the year at the end of a title.
enum PhoneTitle {
    static func split(_ title: String) -> (name: String, year: String?) {
        let name = StreamNitStyle.displayName(title)
        guard let range = name.range(of: #"\s*[\(\[](19|20)\d{2}[\)\]]\s*$"#, options: .regularExpression), range.lowerBound > name.startIndex else { return (name, nil) }
        return (String(name[..<range.lowerBound]), String(name[range].filter(\.isNumber)))
    }
}

// MARK: Pictures

/// Fills the whole screen behind a page, also below the menu. A film without a wide picture gets its poster, blurred.
struct PhoneBackdrop: View {
    @Environment(\.phoneLayout) private var layout
    @Environment(\.streamPalette) private var palette
    let backdrop: URL?
    let poster: URL?
    /// True until it is known whether there is a wide picture. The last one stays until then.
    var waiting = false
    /// Darker, for lists on top of it.
    var dim = 0.0

    var body: some View {
        ZStack {
            palette.background
            PhonePicture(url: poster, blurred: true)
            if !waiting, backdrop == nil, let poster { posterCard(poster).transition(.opacity) }
            PhonePicture(url: backdrop, blurred: false, waiting: waiting)
            // The text is at the left and the cards are at the bottom.
            LinearGradient(stops: [.init(color: palette.background.opacity(0.80), location: 0), .init(color: palette.background.opacity(0.46), location: 0.38),
                                   .init(color: palette.background.opacity(0), location: 0.70)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: palette.background.opacity(0.94), location: 0.03), .init(color: palette.background.opacity(0.50), location: 0.30),
                                   .init(color: palette.background.opacity(0), location: 0.60)], startPoint: .bottom, endPoint: .top)
            palette.background.opacity(dim)
        }
        .animation(.easeInOut(duration: 0.35), value: waiting)
        .animation(.easeInOut(duration: 0.35), value: poster)
    }

    private func posterCard(_ url: URL) -> some View {
        PhonePicture(url: url, blurred: false)
            .frame(width: layout.size.height * 0.40, height: layout.size.height * 0.58)
            .clipShape(RoundedRectangle(cornerRadius: layout(24), style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, layout.contentTrailing + layout(34))
            .padding(.top, layout.size.height * 0.11 + PhoneLayout.bleed)
    }
}

/// Fades from one picture to the next. The old one stays until the new one has loaded.
struct PhonePicture: View {
    let url: URL?
    let blurred: Bool
    var waiting = false
    @State private var shown: (url: URL, image: UIImage)?

    private struct Key: Hashable { let url: URL?; let waiting: Bool }

    var body: some View {
        Color.clear
            .overlay {
                ZStack {
                    if let shown {
                        Color.clear
                            .overlay { Image(uiImage: shown.image).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
                            .clipped()
                            .id(shown.url)
                            .transition(.opacity)
                    }
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: Key(url: url, waiting: waiting)) {
                guard !waiting, shown?.url != url else { return }
                var image: UIImage?
                if let url { image = await ArtworkDiagnostics.image(for: url, maximumPixelSize: blurred ? 420 : 1200) }
                if blurred, let sharp = image { image = await Task.detached(priority: .userInitiated) { PhoneBlur.make(sharp) }.value }
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.45)) { shown = url.flatMap { url in image.map { (url, $0) } } }
            }
    }
}

/// Blurs a picture once. A live blur of the whole screen would be drawn again for every frame.
enum PhoneBlur {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func make(_ image: UIImage) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        let scale = 160 / CGFloat(max(1, source.width))
        let small = CIImage(cgImage: source).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: 11)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35]).cropped(to: small.extent.integral)
        return context.createCGImage(blurred, from: small.extent.integral).map { UIImage(cgImage: $0) }
    }
}

/// Puts a picture behind a page and lets it reach all edges. Pages themselves start next to the menu.
struct PhoneFullBleed<Picture: View>: ViewModifier {
    @Environment(\.phoneLayout) private var layout
    @ViewBuilder let picture: Picture

    func body(content: Content) -> some View {
        content.background(alignment: .topLeading) {
            picture
                .frame(width: layout.size.width, height: layout.size.height + 2 * PhoneLayout.bleed)
                .clipped()
                .offset(x: -layout.contentLeading, y: -PhoneLayout.bleed)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    func phoneFullBleed<Picture: View>(@ViewBuilder _ picture: () -> Picture) -> some View {
        modifier(PhoneFullBleed(picture: picture))
    }
}

// MARK: Scrolling

private struct PhoneScrollKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

/// A page whose first screen is the picture. Everything else follows below, and the picture gets darker on the way.
struct PhoneStage<Content: View>: View {
    @Environment(\.phoneLayout) private var layout
    @Binding var dim: Double
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, layout(10))
                .background { GeometryReader { geometry in Color.clear.preference(key: PhoneScrollKey.self, value: -geometry.frame(in: .named("stage")).minY) } }
        }
        // Room for the line around the first card.
        .padding(.leading, -layout(10))
        .coordinateSpace(name: "stage")
        .onPreferenceChange(PhoneScrollKey.self) { distance in
            // In steps, so that a page is not drawn again for every point.
            let next = (min(1, max(0, distance / layout(220))) * 20).rounded() / 20 * 0.78
            if next != dim { dim = next }
        }
    }
}

// MARK: The title area

struct PhoneHero<Buttons: View>: View {
    @Environment(\.phoneLayout) private var layout
    var label: String? = nil
    let title: String
    var facts = PhoneFacts()
    var detail: String? = nil
    var titleSize: CGFloat = 40
    @ViewBuilder let buttons: Buttons

    var body: some View {
        let parts = PhoneTitle.split(title)
        VStack(alignment: .leading, spacing: layout(7)) {
            VStack(alignment: .leading, spacing: 0) {
                if let label { Text(label).phoneFont(14).opacity(0.86) }
                Text(parts.name).phoneFont(titleSize).lineLimit(layout.isPad ? 2 : 1).minimumScaleFactor(0.55)
                    .accessibilityIdentifier("heroTitle")
            }
            PhoneFactLine(facts: facts, year: facts.year ?? parts.year, detail: detail)
            if layout.isPad, let plot = facts.plot {
                Text(plot).phoneFont(15, bold: false).lineSpacing(layout(3)).lineLimit(3).foregroundStyle(.white.opacity(0.88))
                    .frame(maxWidth: layout(470), alignment: .leading)
            }
            HStack(spacing: layout(9)) { buttons }.padding(.top, layout(5))
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 1)
        .frame(maxWidth: min(layout(500), layout.size.width * 0.62), alignment: .leading)
    }
}

struct PhoneFactLine: View {
    @Environment(\.phoneLayout) private var layout
    let facts: PhoneFacts
    var year: String? = nil
    var detail: String? = nil

    var body: some View {
        let words = [detail, facts.genre.map { $0.split(separator: ",").prefix(2).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ") },
                     year ?? facts.year, facts.runtime].compactMap { $0 }
        HStack(spacing: layout(13)) {
            if let rating = facts.rating {
                HStack(spacing: layout(4)) {
                    Image(systemName: "star.fill").font(.system(size: layout(11))).foregroundStyle(Color(red: 1, green: 0.83, blue: 0.36))
                    Text(rating)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Rated \(rating)")
            }
            if !words.isEmpty { Text(words.joined(separator: " · ")).lineLimit(1) }
        }
        .phoneFont(14.5)
        // Keeps its place while the facts load.
        .frame(height: layout(20))
    }
}

/// The cream line around what is chosen.
struct PhoneChosenEdge: View {
    @Environment(\.streamPalette) private var palette
    let radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius + 5, style: .continuous).strokeBorder(palette.cream, lineWidth: 2.5).padding(-5)
    }
}
