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

enum ArtworkDiagnostics {
    static func image(for url: URL) async -> UIImage? { await ArtworkPipeline.shared.image(for: url) }
    static func snapshot() async -> (hits: Int, misses: Int, pending: Int) {
        await ArtworkPipeline.shared.statistics()
    }
    static func clear() async { await ArtworkPipeline.shared.clear() }
}

private actor ArtworkPermits {
    private var available = 4
    private var waiters: [CheckedContinuation<Void, Never>] = []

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
    private let permits = ArtworkPermits()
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
