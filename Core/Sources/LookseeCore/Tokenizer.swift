import Foundation

/// Splits text into the word pieces the model was trained on (byte pair encoding, as in CLIP).
struct Tokenizer: Sendable {
    static let length = 77
    static let end: Int32 = 49407
    private static let start: Int32 = 49406

    private struct Pair: Hashable {
        let first: String
        let second: String
    }

    private let ranks: [Pair: Int]
    private let ids: [String: Int32]
    private let letters: [UInt8: String]

    init(merges url: URL) throws {
        // Bytes that don't print stand in as other characters, in this fixed order.
        let printable = Array(33...126) + Array(161...172) + Array(174...255)
        let others = (0...255).filter { !printable.contains($0) }
        var letters: [UInt8: String] = [:]
        for byte in printable { letters[UInt8(byte)] = String(UnicodeScalar(byte)!) }
        for (offset, byte) in others.enumerated() { letters[UInt8(byte)] = String(UnicodeScalar(256 + offset)!) }
        self.letters = letters

        var ranks: [Pair: Int] = [:]
        var pieces = (printable + others).map { letters[UInt8($0)]! }
        pieces += pieces.map { $0 + "</w>" }
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 2 else { continue }
            ranks[Pair(first: String(parts[0]), second: String(parts[1]))] = ranks.count
            pieces.append(String(parts[0] + parts[1]))
        }
        self.ranks = ranks
        ids = Dictionary(pieces.enumerated().map { ($1, Int32($0)) }, uniquingKeysWith: { first, _ in first })
    }

    func encode(_ text: String) -> [Int32] {
        var result = [Self.start]
        for word in text.lowercased().matches(of: /'s|'t|'re|'ve|'m|'ll|'d|\p{L}+|\p{N}|[^\s\p{L}\p{N}]+/) {
            result += pieces(of: String(word.output)).compactMap { ids[$0] }
        }
        return result.prefix(Self.length - 1) + [Self.end]
    }

    private func pieces(of word: String) -> [String] {
        var parts = word.utf8.map { letters[$0]! }
        parts[parts.count - 1] += "</w>"
        while parts.count > 1 {
            let best = (0..<parts.count - 1)
                .compactMap { index in ranks[Pair(first: parts[index], second: parts[index + 1])].map { (index, $0) } }
                .min { $0.1 < $1.1 }
            guard let (index, _) = best else { break }
            parts[index...index + 1] = [parts[index] + parts[index + 1]]
        }
        return parts
    }
}
