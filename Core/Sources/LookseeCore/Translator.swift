import Foundation
import FoundationModels

/// Turns a search in another script into English, which is what the picture model and the descriptions speak.
/// Uses the on-device model and takes about a second, so words visible in images are matched first.
public actor Translator {
    private let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    private var known: [String: String] = [:]

    public init() {}

    public static func isNeeded(for text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value >= 0x0250 }
    }

    /// - Parameter isRepeat: Set when the same search runs again because the library grew. Never asks the model.
    public func english(for text: String, isRepeat: Bool = false) async -> String? {
        if let answer = known[text] { return answer }
        guard Self.isNeeded(for: text), !isRepeat, model.availability == .available else { return nil }
        let session = LanguageModelSession(
            model: model, instructions: "Translate the search phrase into plain English. Reply with the translation only."
        )
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 40)
        guard let answer = try? await session.respond(to: text, options: options).content else { return nil }
        known[text] = answer
        return answer
    }
}
