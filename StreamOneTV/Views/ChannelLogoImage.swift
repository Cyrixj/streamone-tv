import SwiftUI
import Foundation
import ImageIO
import UIKit

struct ChannelLogoImage: View {
    let url: URL?

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "tv")
                    .resizable()
                    .scaledToFit()
                    .padding(24)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await ChannelLogoPipeline.shared.image(for: url)
        }
        .accessibilityHidden(true)
    }
}

private actor ChannelLogoPipeline {
    static let shared = ChannelLogoPipeline()

    private let cache = NSCache<NSURL, UIImage>()
    private let session: URLSession
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: configuration)
        cache.totalCostLimit = 24 * 1_024 * 1_024
    }

    func image(for url: URL) async -> UIImage? {
        let key = url as NSURL
        if let cached = cache.object(forKey: key) { return cached }
        if let task = inFlight[url] { return await task.value }

        let session = self.session
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (bytes, response) = try? await session.bytes(for: request),
                  let response = response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode) else { return nil }
            if let mimeType = response.mimeType, !mimeType.lowercased().hasPrefix("image/") { return nil }
            let maximumBytes: Int64 = 8 * 1_024 * 1_024
            guard response.expectedContentLength <= 0 || response.expectedContentLength <= maximumBytes else { return nil }
            var imageData: [UInt8] = []
            if response.expectedContentLength > 0 {
                imageData.reserveCapacity(Int(response.expectedContentLength))
            }
            do {
                for try await byte in bytes {
                    guard imageData.count < Int(maximumBytes) else { return nil }
                    imageData.append(byte)
                }
            } catch {
                return nil
            }
            return Self.downsample(Data(imageData))
        }
        inFlight[url] = task
        let loaded = await task.value
        inFlight[url] = nil
        if let loaded {
            let pixelCost = (loaded.cgImage?.bytesPerRow ?? 0) * (loaded.cgImage?.height ?? 0)
            cache.setObject(loaded, forKey: key, cost: pixelCost)
        }
        return loaded
    }

    private nonisolated static func downsample(_ data: Data) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbnailOptions: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 420
        ] as CFDictionary
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}
