import SwiftUI
import ImageIO
#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#else
import AppKit
public typealias PlatformImage = NSImage
#endif

/// Memory + disk image cache with downsampled decoding.
public actor ImageLoader {
    public static let shared = ImageLoader()

    private let memory = NSCache<NSURL, CGImageBox>()
    private var inFlight: [URL: Task<CGImage?, Never>] = [:]
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 600 << 20,
                                directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                                    .appendingPathComponent("Artwork"))
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: cfg)
    }()

    final class CGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ i: CGImage) { image = i }
    }

    init() { memory.totalCostLimit = 200 << 20 }

    /// Drops an image from memory (its file was replaced).
    public func forget(_ url: URL) {
        memory.removeObject(forKey: url as NSURL)
    }

    nonisolated public func cached(_ url: URL) -> CGImage? {
        memory.object(forKey: url as NSURL)?.image
    }

    public func image(for url: URL, maxPixel: Int) async -> CGImage? {
        if let c = memory.object(forKey: url as NSURL) { return c.image }
        if let t = inFlight[url] { return await t.value }
        let session = self.session
        let task = Task<CGImage?, Never> {
            let data: Data?
            if url.isFileURL { data = try? Data(contentsOf: url) }
            else { data = try? await session.data(from: url).0 }
            guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        inFlight[url] = task
        let img = await task.value
        inFlight[url] = nil
        if let img { memory.setObject(CGImageBox(img), forKey: url as NSURL, cost: img.bytesPerRow * img.height) }
        return img
    }
}

/// Async artwork with fade-in and a tasteful placeholder.
public struct ArtworkImage: View {
    let url: URL?
    let contentMode: ContentMode
    let placeholderIcon: String?
    let maxPixel: Int

    @State private var image: CGImage?
    @State private var failed = false

    public init(_ url: URL?, contentMode: ContentMode = .fill, placeholderIcon: String? = "film", maxPixel: Int = 900) {
        self.url = url
        self.contentMode = contentMode
        self.placeholderIcon = placeholderIcon
        self.maxPixel = maxPixel
        _image = State(initialValue: url.flatMap { ImageLoader.shared.cached($0) })
    }

    public var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [Color.adaptive(light: (0.86, 0.85, 0.84, 1), dark: (0.16, 0.16, 0.16, 1)),
                                        Color.adaptive(light: (0.8, 0.79, 0.78, 1), dark: (0.10, 0.10, 0.10, 1))], startPoint: .top, endPoint: .bottom)
                    .overlay {
                        if let placeholderIcon, failed || url == nil {
                            Image(systemName: placeholderIcon)
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.25))
                        }
                    }
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let c = ImageLoader.shared.cached(url) { image = c; return }
            let img = await ImageLoader.shared.image(for: url, maxPixel: maxPixel)
            withAnimation(.easeOut(duration: 0.25)) {
                image = img
                failed = img == nil
            }
        }
    }
}
