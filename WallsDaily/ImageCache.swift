import SwiftUI
import UIKit
import ImageIO

/// Fast image loading for wallpaper grids.
///
/// Why the app felt slow before: plain `AsyncImage` has no usable cache,
/// so every cell re-downloaded and re-decoded its thumbnail while scrolling,
/// and the detail screen decoded the full multi-megapixel original.
///
/// This loader fixes that with:
/// - a shared in-memory cache of *downsampled* images (decoded at display
///   size via ImageIO, never at full resolution in the grid),
/// - a large on-disk `URLCache`, so thumbnails survive app relaunches,
/// - request de-duplication: the same URL is only fetched once, however
///   many cells ask for it,
/// - prefetching of upcoming thumbnails at low priority.
final class ImageLoader {
    static let shared = ImageLoader()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        // 64 MB in memory, 512 MB on disk: a whole browsing session of
        // thumbnails (and recently viewed wallpapers) stays cached.
        config.urlCache = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 512 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    private init() {
        memoryCache.countLimit = 300
        memoryCache.totalCostLimit = 128 * 1024 * 1024  // ~128 MB of pixels
    }

    private func key(for url: URL, maxPixelSize: Int) -> String {
        "\(url.absoluteString)|\(maxPixelSize)"
    }

    /// Synchronous cache hit, so recycled cells render instantly with no
    /// placeholder flash.
    func cachedImage(for url: URL, maxPixelSize: Int) -> UIImage? {
        memoryCache.object(forKey: key(for: url, maxPixelSize: maxPixelSize) as NSString)
    }

    func image(for url: URL, maxPixelSize: Int) async -> UIImage? {
        let cacheKey = key(for: url, maxPixelSize: maxPixelSize)
        if let hit = memoryCache.object(forKey: cacheKey as NSString) {
            return hit
        }

        // De-duplicate: join the existing fetch instead of starting another.
        let task: Task<UIImage?, Never>
        lock.lock()
        if let existing = inFlight[cacheKey] {
            task = existing
            lock.unlock()
        } else {
            let session = self.session
            task = Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return nil }
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.setValue("WallsDaily/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
                guard let (data, _) = try? await session.data(for: request),
                      let image = Self.downsample(data: data, maxPixelSize: maxPixelSize)
                else { return nil }
                let cost = Int(image.size.width * image.size.height * 4)
                self.memoryCache.setObject(image, forKey: cacheKey as NSString, cost: cost)
                return image
            }
            inFlight[cacheKey] = task
            lock.unlock()
        }

        let result = await task.value
        lock.lock()
        inFlight[cacheKey] = nil
        lock.unlock()
        return result
    }

    /// Warm the cache for thumbnails that are about to scroll into view.
    func prefetch(urls: [URL], maxPixelSize: Int) {
        for url in urls where cachedImage(for: url, maxPixelSize: maxPixelSize) == nil {
            Task.detached(priority: .utility) { [weak self] in
                _ = await self?.image(for: url, maxPixelSize: maxPixelSize)
            }
        }
    }

    /// Decode at (at most) the size that will be displayed. A 4000px
    /// wallpaper shown in a 170pt cell otherwise costs ~50 MB of RAM and a
    /// visible hitch; downsampled it costs well under 1 MB.
    private static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, thumbnailOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}

/// Drop-in replacement for `AsyncImage` backed by `ImageLoader`.
/// `maxPixelSize` should be roughly the display size in pixels
/// (points x screen scale); the image is decoded no larger than that.
struct CachedImage: View {
    let url: URL?
    var maxPixelSize: Int = 600
    var placeholderColor: Color = Color.white.opacity(0.08)

    @State private var image: UIImage?

    init(url: URL?, maxPixelSize: Int = 600,
         placeholderColor: Color = Color.white.opacity(0.08)) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.placeholderColor = placeholderColor
        // Instant render for anything already in memory.
        if let url, let hit = ImageLoader.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) {
            _image = State(initialValue: hit)
        }
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholderColor
            }
        }
        .task(id: url) {
            guard let url else { return }
            if let hit = ImageLoader.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) {
                image = hit
                return
            }
            let loaded = await ImageLoader.shared.image(for: url, maxPixelSize: maxPixelSize)
            // The cell may have been recycled for another wallpaper while
            // loading; .task cancellation handles that for us.
            if !Task.isCancelled, let loaded {
                image = loaded
            }
        }
    }
}
