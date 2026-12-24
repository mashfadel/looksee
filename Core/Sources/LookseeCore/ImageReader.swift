import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Opens images and pulls out their size, tags and text.
public enum ImageReader {
    public struct Glance: Sendable {
        public var width: Int
        public var height: Int
        public var tags: [String]
        public var lines: [TextLine]
        public var look: Data
    }

    /// Decodes a downsampled copy, so a 50 MP photo never lands in memory at full size.
    public static func downsample(_ url: URL, to maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }

    /// Pixel size as displayed, honoring EXIF rotation, without decoding the image.
    public static func pixelSize(_ url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? (height, width) : (width, height)
    }

    /// Makes a thumbnail, looks at what the picture shows and reads its text quickly. Takes a fraction of a second.
    @concurrent
    public static func glance(_ url: URL, thumbnail: URL, looker: Looker?) async -> Glance? {
        guard let size = pixelSize(url), let image = downsample(url, to: 2200) else { return nil }
        let small = shrink(image, to: 720)
        writeThumbnail(of: small, to: thumbnail)
        async let labels = try? ImageRequestHandler(small).perform(ClassifyImageRequest())
        async let lines = try? text(in: image, level: .fast)
        async let look = try? looker?.look(at: small)
        let tags = (await labels ?? []).filter { $0.confidence > 0.35 }.prefix(12)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        return Glance(width: size.width, height: size.height, tags: Array(tags), lines: await lines ?? [], look: await look ?? Data())
    }

    /// Reads the text in an image carefully, in any language. The first call after a restart can be slow while the
    /// system prepares its model, and it can fail when the Mac is busy, so callers should be ready to try again.
    @concurrent
    public static func readText(_ url: URL) async throws -> [TextLine] {
        guard let image = downsample(url, to: 2200) else { return [] }
        return try await text(in: image, level: .accurate)
    }

    private static func text(in image: CGImage, level: RecognizeTextRequest.RecognitionLevel) async throws -> [TextLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = level
        request.automaticallyDetectsLanguage = level == .accurate
        request.usesLanguageCorrection = level == .accurate
        // The quick reader sees letters in textures and foliage, so it has to be surer.
        let threshold: Float = level == .accurate ? 0.25 : 0.45
        return try await ImageRequestHandler(image).perform(request).compactMap { observation in
            guard let best = observation.topCandidates(1).first, best.confidence > threshold else { return nil }
            let box = observation.boundingBox.cgRect
            return TextLine(
                text: best.string,
                box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            )
        }
    }

    private static func shrink(_ image: CGImage, to maxPixels: Int) -> CGImage {
        let scale = Double(maxPixels) / Double(max(image.width, image.height))
        guard scale < 1 else { return image }
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    static func writeThumbnail(of image: CGImage, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.7,
        ] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }
}
