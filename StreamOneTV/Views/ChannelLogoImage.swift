import SwiftUI
import CryptoKit
import ImageIO
import UIKit

struct ChannelLogoImage: View {
    @Environment(\.streamPalette) private var palette
    let url: URL?
    var localData: Data? = nil
    var fill = false
    var showsPlaceholder = true
    var placeholderTitle: String? = nil
    var maximumPixelSize = 420
    @State private var image: UIImage?
    private struct ArtworkKey: Hashable {
        let url: URL?
        let localData: Data?
        let maximumPixelSize: Int
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if let placeholderTitle {
                GeometryReader { geo in
                    ZStack {
                        LinearGradient(colors: [palette.raised, palette.surface, palette.background],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Text(placeholderTitle)
                            .font(.system(size: min(24, max(10, geo.size.width * 0.12)), weight: .medium, design: .serif))
                            .multilineTextAlignment(.center).lineLimit(3).padding(8)
                    }
                }
            } else if showsPlaceholder {
                Image(systemName: "tv").resizable().scaledToFit()
                    .padding(12).foregroundStyle(.secondary)
            } else {
                Color.clear
            }
        }
        .task(id: ArtworkKey(url: url, localData: localData, maximumPixelSize: maximumPixelSize)) {
            image = nil
            if let localData, let local = UIImage(data: localData) {
                image = await local.byPreparingForDisplay() ?? local
                return
            }
            guard let url else { return }
            let loaded = await ArtworkPipeline.shared.image(for: url, maximumPixelSize: maximumPixelSize)
            guard !Task.isCancelled else { return }
            image = loaded
        }
        .accessibilityHidden(true)
    }
}

/// The colors of a channel tile. A logo gets a background from its own color on which it stays readable.
struct ChannelTileStyle: Equatable {
    struct Tone: Equatable {
        var hue: Double
        var saturation: Double
        var brightness: Double
        var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }
    }

    let tile: Tone
    let accent: Tone?

    /// Nil if the image has no visible pixels.
    static func make(for image: CGImage) -> Self? {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var edge = (count: 0, solid: 0, red: 0.0, green: 0.0, blue: 0.0)
        var visible = 0
        var light = 0.0
        // The most common strong color, by hue.
        var bins = [(weight: Double, red: Double, green: Double, blue: Double)](repeating: (0, 0, 0, 0), count: 12)
        for y in 0..<side {
            for x in 0..<side {
                let index = (y * side + x) * 4
                let alpha = Double(pixels[index + 3]) / 255
                let onEdge = x == 0 || y == 0 || x == side - 1 || y == side - 1
                if onEdge { edge.count += 1 }
                guard alpha > 0.5 else { continue }
                let red = min(1, Double(pixels[index]) / 255 / alpha)
                let green = min(1, Double(pixels[index + 1]) / 255 / alpha)
                let blue = min(1, Double(pixels[index + 2]) / 255 / alpha)
                visible += 1
                light += 0.2126 * red + 0.7152 * green + 0.0722 * blue
                if onEdge, alpha > 0.95 {
                    edge.solid += 1
                    edge.red += red
                    edge.green += green
                    edge.blue += blue
                }
                let tone = Self.tone(red, green, blue)
                let weight = tone.saturation * tone.brightness
                guard weight > 0.15 else { continue }
                let bin = min(11, Int(tone.hue * 12))
                bins[bin].weight += weight
                bins[bin].red += red * weight
                bins[bin].green += green * weight
                bins[bin].blue += blue * weight
            }
        }
        guard visible > 0 else { return nil }

        var strong: Tone?
        if let bin = bins.max(by: { $0.weight < $1.weight }), bin.weight > Double(visible) * 0.04 {
            strong = Self.tone(bin.red / bin.weight, bin.green / bin.weight, bin.blue / bin.weight)
        }
        let accent = strong.map { Tone(hue: $0.hue, saturation: min($0.saturation, 0.55), brightness: 0.95) }
        if edge.solid * 10 >= edge.count * 9 {
            // The logo brings its own background, so continue it to the edges of the tile.
            let solid = Double(edge.solid)
            return Self(tile: Self.tone(edge.red / solid, edge.green / solid, edge.blue / solid), accent: accent)
        }
        let hue = strong?.hue ?? 0.67
        let isLight = light / Double(visible) > 0.42
        let tile = isLight
            ? Tone(hue: hue, saturation: strong == nil ? 0.18 : min(0.55, strong?.saturation ?? 0), brightness: 0.30)
            : Tone(hue: hue, saturation: strong == nil ? 0.02 : 0.12, brightness: 0.96)
        return Self(tile: tile, accent: accent)
    }

    private static func tone(_ red: Double, _ green: Double, _ blue: Double) -> Tone {
        let high = max(red, green, blue), range = high - min(red, green, blue)
        guard range > 0.0001 else { return Tone(hue: 0, saturation: 0, brightness: high) }
        var hue: Double
        if high == red { hue = (green - blue) / range }
        else if high == green { hue = (blue - red) / range + 2 }
        else { hue = (red - green) / range + 4 }
        hue /= 6
        if hue < 0 { hue += 1 }
        return Tone(hue: hue, saturation: range / high, brightness: high)
    }

    /// Colors for a channel without a logo. The same name always gets the same ones.
    static func placeholder(for name: String) -> (tile: Color, ink: Color) {
        let choices: [(UInt32, UInt32)] = [(0xD9484F, 0xFFFFFF), (0x8CC6F5, 0x12306B), (0xD5E6F8, 0x12306B),
                                          (0xA5A1EC, 0x1C1850), (0xB92A3A, 0xFFFFFF), (0xF4F1EA, 0xB3202C),
                                          (0xF2C14E, 0x3A2600), (0x2F6FD0, 0xFFFFFF), (0x1F7A56, 0xFFFFFF)]
        let sum = name.uppercased().unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value }
        let (tile, ink) = choices[Int(sum % UInt32(choices.count))]
        return (color(tile), color(ink))
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// A channel logo on a tile in its own color, or the channel's name if it has no logo.
struct ChannelTile: View {
    @Environment(\.streamPalette) private var palette
    let name: String
    let url: URL?
    var localData: Data? = nil
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 25
    var textSize: CGFloat = 32
    var onAccent: ((Color?) -> Void)? = nil
    private struct Artwork {
        let image: UIImage
        let style: ChannelTileStyle?
    }
    private struct Key: Hashable {
        let url: URL?
        let localData: Data?
    }
    @State private var artwork: Artwork?
    @State private var finished = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let placeholder = ChannelTileStyle.placeholder(for: name)
        let waiting = !finished && (url != nil || localData != nil)
        shape.fill(artwork.map { $0.style?.tile.color ?? palette.raised } ?? (waiting ? palette.raised : placeholder.tile))
            .overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.16), .black.opacity(0.08)],
                                                 startPoint: .top, endPoint: .bottom)) }
            .overlay {
                if let artwork {
                    Image(uiImage: artwork.image).resizable().aspectRatio(contentMode: .fit)
                        .padding(.horizontal, width * 0.08).padding(.vertical, height * 0.11)
                } else if !waiting {
                    Text(name).font(StreamNitStyle.font(textSize, bold: true)).foregroundStyle(placeholder.ink)
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.5).padding(.horizontal, 10)
                }
            }
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
            .frame(width: width, height: height)
            .task(id: Key(url: url, localData: localData)) {
                artwork = nil
                finished = false
                let loaded = await load()
                guard !Task.isCancelled else { return }
                artwork = loaded
                finished = true
                onAccent?(loaded?.style?.accent?.color)
            }
            .accessibilityHidden(true)
    }

    private func load() async -> Artwork? {
        var image: UIImage?
        if let localData, let local = UIImage(data: localData) { image = await local.byPreparingForDisplay() ?? local }
        if image == nil, let url { image = await ArtworkPipeline.shared.image(for: url) }
        guard let image else { return nil }
        let style = await Task.detached(priority: .utility) { image.cgImage.flatMap(ChannelTileStyle.make) }.value
        return Artwork(image: image, style: style)
    }
}

enum ArtworkDiagnostics {
    static func image(for url: URL, maximumPixelSize: Int = 420) async -> UIImage? {
        await ArtworkPipeline.shared.image(for: url, maximumPixelSize: maximumPixelSize)
    }
    static func snapshot() async -> (hits: Int, misses: Int, pending: Int) {
        await ArtworkPipeline.shared.statistics()
    }
    static func clear() async { await ArtworkPipeline.shared.clear() }
}

/// Limits how many requests run at the same time.
actor RequestPermits {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ available: Int) { self.available = available }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { available += 1 }
        else { waiters.removeFirst().resume() }
    }
}

private actor ArtworkPipeline {
    static let shared = ArtworkPipeline()
    private struct Key: Hashable {
        let url: URL
        let maximumPixelSize: Int
    }
    private struct Request {
        let id: UUID
        let task: Task<UIImage?, Never>
        var subscribers: Set<UUID>
    }

    private let cache = NSCache<NSString, UIImage>()
    private let permits = RequestPermits(4)
    private let session: URLSession
    private let directory: URL
    private var requests: [Key: Request] = [:]
    private var writes = 0
    private var hits = 0
    private var misses = 0
    private let diskLimit = 128 * 1024 * 1024

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StreamOneTVArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 400
    }

    func image(for url: URL, maximumPixelSize: Int = 420) async -> UIImage? {
        let key = Key(url: url, maximumPixelSize: maximumPixelSize)
        if maximumPixelSize == 420 {
            let large = Key(url: url, maximumPixelSize: 1200)
            if let cached = cache.object(forKey: cacheName(for: large) as NSString) { hits += 1; return cached }
            if requests[large] != nil { return await image(for: url, maximumPixelSize: 1200) }
        }
        let cacheKey = cacheName(for: key) as NSString
        if let cached = cache.object(forKey: cacheKey) { hits += 1; return cached }
        misses += 1
        let subscriber = UUID()
        let requestID: UUID
        let task: Task<UIImage?, Never>
        if var request = requests[key] {
            request.subscribers.insert(subscriber)
            requests[key] = request
            requestID = request.id
            task = request.task
        } else {
            requestID = UUID()
            let diskURL = fileURL(for: key)
            let session = self.session
            let permits = self.permits
            task = Task.detached(priority: .utility) { [weak self] in
                // Decode here. Otherwise the image is decoded while the screen is being drawn.
                if let image = await self?.readDisk(diskURL) { return image.preparingForDisplay() ?? image }
                await permits.acquire()
                guard !Task.isCancelled else { await permits.release(); return nil }
                let image = await Self.download(url, session: session, maximumPixelSize: maximumPixelSize)
                await permits.release()
                guard !Task.isCancelled else { return nil }
                if let image, let data = image.pngData() {
                    await self?.writeDisk(data, to: diskURL)
                }
                return image
            }
            requests[key] = Request(id: requestID, task: task, subscribers: [subscriber])
        }

        let loaded = await withTaskCancellationHandler(operation: { await task.value }, onCancel: {
            Task { await self.release(key: key, requestID: requestID, subscriber: subscriber) }
        })
        if !Task.isCancelled, let loaded {
            let cost = (loaded.cgImage?.bytesPerRow ?? 0) * (loaded.cgImage?.height ?? 0)
            cache.setObject(loaded, forKey: cacheKey, cost: cost)
        }
        release(key: key, requestID: requestID, subscriber: subscriber)
        return Task.isCancelled ? nil : loaded
    }

    func statistics() -> (hits: Int, misses: Int, pending: Int) { (hits, misses, requests.count) }

    func clear() {
        for request in requests.values { request.task.cancel() }
        requests.removeAll()
        cache.removeAllObjects()
        hits = 0
        misses = 0
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "png" && file.deletingPathExtension().lastPathComponent.count == 64 {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func release(key: Key, requestID: UUID, subscriber: UUID) {
        guard var request = requests[key], request.id == requestID else { return }
        request.subscribers.remove(subscriber)
        if request.subscribers.isEmpty {
            request.task.cancel()
            requests[key] = nil
        } else {
            requests[key] = request
        }
    }

    private func cacheName(for key: Key) -> String {
        let source = key.url.absoluteString + (key.maximumPixelSize == 420 ? "" : "#size=\(key.maximumPixelSize)")
        return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func fileURL(for key: Key) -> URL {
        directory.appendingPathComponent(cacheName(for: key)).appendingPathExtension("png")
    }

    private func readDisk(_ url: URL) -> UIImage? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate,
              Date().timeIntervalSince(modified) < 7 * 24 * 60 * 60,
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return image
    }

    private func writeDisk(_ data: Data, to url: URL) {
        guard data.count < 4 * 1024 * 1024 else { return }
        try? data.write(to: url, options: .atomic)
        writes += 1
        guard writes.isMultiple(of: 32) || writes == 1 else { return }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        let entries = files.compactMap { file -> (URL, Int, Date)? in
            guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var total = entries.reduce(0) { $0 + $1.1 }
        var count = entries.count
        for (file, size, date) in entries where total > diskLimit || count > 2_000 || Date().timeIntervalSince(date) > 7 * 24 * 60 * 60 {
            if (try? FileManager.default.removeItem(at: file)) != nil {
                total -= size
                count -= 1
            }
        }
    }

    private nonisolated static func download(_ url: URL, session: URLSession, maximumPixelSize: Int) async -> UIImage? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (file, response) = try? await session.download(for: request) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard !Task.isCancelled, let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              response.mimeType?.lowercased().hasPrefix("image/") != false,
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 8 * 1024 * 1024 else { return nil }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file as CFURL, options) else { return nil }
        let thumbnailOptions: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ] as CFDictionary
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}
