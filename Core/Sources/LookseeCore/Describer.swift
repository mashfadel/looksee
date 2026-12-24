import Foundation
import FoundationModels

/// Writes a short description of an image with the Apple Intelligence model on this Mac.
/// Nothing is sent anywhere.
public struct Describer: Sendable {
    public struct Notes: Sendable {
        public var summary: String
        public var keywords: [String]
    }

    public enum Status: Sendable, Equatable {
        case ready, turnedOff, downloading, unsupported
    }

    public enum Failure: Error {
        /// The model is busy or not ready. The same image can be tried again later.
        case later
        /// The model will not describe this image.
        case declined
    }

    @Generable
    struct Answer {
        @Guide(description: "One or two plain sentences saying what is shown: the main subject, where it is, its colors, and what is happening. For a screenshot, name the kind of app or document and what it is about.")
        var summary: String
        @Guide(description: "Single lowercase words a person might type to find this image later: objects, place, activity, colors, topic, and everyday synonyms.", .count(6...12))
        var keywords: [String]
    }

    private let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)

    public init() {}

    public var status: Status {
        switch model.availability {
        case .available: model.capabilities.contains(.vision) ? .ready : .unsupported
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable(.modelNotReady): .downloading
        case .unavailable: .unsupported
        }
    }

    @concurrent
    public func describe(_ url: URL, text: String, isScreenshot: Bool) async throws -> Notes {
        guard let image = ImageReader.downsample(url, to: 768) else { throw Failure.declined }
        let session = LanguageModelSession(
            model: model,
            instructions: "You describe images so their owner can find them again by searching. Be concrete and factual. Only mention what is visible."
        )
        let kind = isScreenshot ? "screenshot" : "image"
        let excerpt = text.prefix(300)
        do {
            let answer = try await session.respond(
                generating: Answer.self,
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 220)
            ) {
                "Describe this \(kind)."
                if !excerpt.isEmpty { "Some of the text in it: \(excerpt)" }
                Attachment(image)
            }.content
            return Notes(summary: answer.summary, keywords: answer.keywords)
        } catch is CancellationError {
            throw CancellationError()
        } catch LanguageModelError.rateLimited {
            throw Failure.later
        } catch {
            if status != .ready { throw Failure.later }
            throw Failure.declined
        }
    }
}
