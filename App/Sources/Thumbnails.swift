import AppKit
import LookseeCore

/// Decoded thumbnails, kept in memory while they are useful.
final class Thumbnails {
    private let cache = NSCache<NSNumber, NSImage>()
    private let location: (Int64) -> URL

    init(location: @escaping (Int64) -> URL) {
        self.location = location
        cache.totalCostLimit = 400_000_000
    }

    func cached(_ id: Int64) -> NSImage? { cache.object(forKey: NSNumber(value: id)) }

    func load(_ id: Int64) async -> NSImage? {
        if let image = cached(id) { return image }
        guard let decoded = await Self.decode(location(id), 720) else { return nil }
        let image = NSImage(cgImage: decoded, size: .zero)
        cache.setObject(image, forKey: NSNumber(value: id), cost: decoded.bytesPerRow * decoded.height)
        return image
    }

    /// A long strip has almost nothing left at thumbnail size, so it comes from the original.
    func load(_ record: ImageRecord) async -> NSImage? {
        guard record.aspectRatio > 3.2 || record.aspectRatio < 0.32 else { return await load(record.id) }
        if let image = cached(record.id) { return image }
        guard let decoded = await Self.decode(record.url, 1800) else { return await load(record.id) }
        let image = NSImage(cgImage: decoded, size: .zero)
        cache.setObject(image, forKey: NSNumber(value: record.id), cost: decoded.bytesPerRow * decoded.height)
        return image
    }

    func forget(_ id: Int64) { cache.removeObject(forKey: NSNumber(value: id)) }

    static func full(_ url: URL) async -> NSImage? {
        await decode(url, 3200).map { NSImage(cgImage: $0, size: .zero) }
    }

    @concurrent
    private nonisolated static func decode(_ url: URL, _ size: Int) async -> CGImage? {
        ImageReader.downsample(url, to: size)
    }
}
