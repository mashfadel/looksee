import CoreImage
import CoreML
import Foundation

/// Compares pictures with words. A small model, TinyCLIP, turns both into lists of numbers that are close together when
/// a picture shows what the words say. It ships inside the app and runs on this Mac.
public final class Looker: Sendable {
    static let size = 512
    private static let imageSide = 224

    /// `MLModel` is documented as safe to predict with from several threads. Core ML just doesn't say so in code yet.
    private struct Models: @unchecked Sendable {
        let images: MLModel
        let texts: MLModel
        let tokenizer: Tokenizer
    }

    /// Loaded in the background, so nothing waits for it at launch.
    private let models: Task<Models, any Error>
    /// What a few hundred everyday phrases look like, to tell a real match from a picture that is a little like everything.
    let concepts: [Float]
    /// Names, codes and other words that don't look like anything.
    let names: [Float]

    /// - Parameter folder: Holds the two compiled models, the vocabulary and the everyday phrases.
    public init(folder: URL) throws {
        concepts = Self.floats(try Data(contentsOf: folder.appending(path: "LookConcepts.bin")))
        names = Self.floats(try Data(contentsOf: folder.appending(path: "LookNames.bin")))
        models = Task.detached(priority: .userInitiated) {
            // These are small enough for the processor: about 4 ms per picture, ready at once, and never in the way of the
            // larger models on the Neural Engine.
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuOnly
            func load(_ name: String) throws -> MLModel {
                try MLModel(contentsOf: folder.appending(path: name), configuration: configuration)
            }
            return try Models(
                images: load("LookImage.mlmodelc"), texts: load("LookText.mlmodelc"),
                tokenizer: Tokenizer(merges: folder.appending(path: "LookWords.txt"))
            )
        }
    }

    // MARK: Pictures

    @concurrent
    public func look(at image: CGImage) async throws -> Data {
        guard let pixels = Self.square(image) else { throw CocoaError(.fileReadCorruptFile) }
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pixels)])
        let numbers = Self.floats(try await models.value.images.prediction(from: input))
        return numbers.map(Float16.init).withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// The whole picture squeezed into a square. Cropping would lose the sides of a wide screenshot.
    private static func square(_ image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, imageSide, imageSide, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferCGBitmapContextCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:],
        ] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: imageSide, height: imageSide, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let area = CGRect(x: 0, y: 0, width: imageSide, height: imageSide)
        context.setFillColor(.white)
        context.fill(area)
        context.interpolationQuality = .high
        context.draw(image, in: area)
        return buffer
    }

    // MARK: Words

    /// The same words phrased a few ways, averaged, which is steadier than any one phrasing.
    @concurrent
    public func imagine(_ words: String) async throws -> [Float] {
        var sum = [Float](repeating: 0, count: Self.size)
        for phrase in [words, "a photo of \(words)", "a screenshot of \(words)"] {
            for (index, value) in try await read(phrase).enumerated() { sum[index] += value }
        }
        let length = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return sum.map { $0 / length }
    }

    private func read(_ phrase: String) async throws -> [Float] {
        let models = try await models.value
        let ids = models.tokenizer.encode(phrase)
        let tokens = MLShapedArray<Int32>(
            scalars: ids + Array(repeating: Tokenizer.end, count: Tokenizer.length - ids.count), shape: [1, Tokenizer.length]
        )
        var last = [Float](repeating: 0, count: Tokenizer.length)
        last[ids.count - 1] = 1
        let input = try MLDictionaryFeatureProvider(dictionary: [
            "tokens": MLFeatureValue(shapedArray: tokens),
            "end": MLFeatureValue(shapedArray: MLShapedArray<Float>(scalars: last, shape: [1, Tokenizer.length])),
        ])
        return Self.floats(try await models.texts.prediction(from: input))
    }

    private static func floats(_ output: any MLFeatureProvider) -> [Float] {
        output.featureValue(for: "look")?.multiArrayValue.map { MLShapedArray<Float>(converting: $0).scalars } ?? []
    }

    private static func floats(_ data: Data) -> [Float] {
        data.withUnsafeBytes { $0.bindMemory(to: Float.self).map(\.self) }
    }

    static func unpack(_ look: Data) -> [Float] {
        look.withUnsafeBytes { $0.bindMemory(to: Float16.self).map(Float.init) }
    }
}
