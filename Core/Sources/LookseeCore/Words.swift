import Foundation

/// Turns text into comparable terms, for both the index and the query.
enum Words {
    static let ignored: Set<String> = [
        "a", "an", "the", "of", "in", "on", "with", "for", "my", "that", "this", "where", "is", "was", "are",
        "to", "from", "at", "and", "or", "i", "me", "it", "its", "by", "some", "one", "had", "has", "have",
        "picture", "pictures", "image", "images", "photo", "photos", "pic", "pics", "find", "show", "about",
        "like", "there", "which", "what", "when", "who", "you", "we", "showing", "looking",
    ]

    /// Lowercased words with accents and Arabic vowel marks removed.
    static func split(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var words: [String] = []
        var current = ""
        for scalar in folded.unicodeScalars {
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                switch scalar {
                case "\u{0623}", "\u{0625}", "\u{0622}", "\u{0671}": current.unicodeScalars.append("\u{0627}")
                case "\u{0649}": current.unicodeScalars.append("\u{064A}")
                case "\u{0629}": current.unicodeScalars.append("\u{0647}")
                case "\u{0640}": break
                default: current.unicodeScalars.append(scalar)
                }
            } else if scalar == "'" || scalar == "\u{2019}" || scalar.properties.generalCategory == .nonspacingMark {
                continue
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// A light stem, so "receipts" meets "receipt" and "running" meets "run".
    static func stem(_ word: String) -> String {
        if let first = word.unicodeScalars.first, (0x0600...0x06FF).contains(first.value) {
            return word.hasPrefix("ال") && word.count > 4 ? String(word.dropFirst(2)) : word
        }
        guard word.count > 3, word.utf8.allSatisfy({ (97...122).contains($0) }) else { return word }
        var stem = word
        if stem.hasSuffix("ies"), stem.count > 4 { return stem.dropLast(3) + "y" }
        if ["sses", "shes", "ches", "xes"].contains(where: stem.hasSuffix) { stem.removeLast(2) }
        else if stem.hasSuffix("s"), !stem.hasSuffix("ss"), !stem.hasSuffix("us"), !stem.hasSuffix("is") { stem.removeLast() }
        for suffix in ["ing", "ed"] where stem.hasSuffix(suffix) && stem.count - suffix.count >= 3 {
            let base = stem.dropLast(suffix.count)
            guard base.contains(where: { "aeiouy".contains($0) }) else { break }
            stem = String(base)
            if let last = stem.last, stem.dropLast().last == last, !"lsz".contains(last) { stem.removeLast() }
            break
        }
        if stem.hasSuffix("e"), stem.count > 3 { stem.removeLast() }
        return stem
    }

    /// Terms in text found in an image, with "Wi-Fi" also as "wifi".
    static func writtenTerms(_ text: String) -> [String] {
        let joined = text.replacing(/(\p{L})[-\x{2010}\x{2011}](?=\p{L})/) { $0.output.1 }
        return joined == text ? terms(text) : terms(text) + terms(joined)
    }

    static func terms(_ text: String) -> [String] { split(text).map(stem) }

    static func isOneEditApart(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard abs(a.count - b.count) <= 1 else { return false }
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        if a.count == b.count {
            if i == a.count { return true }
            if a[(i + 1)...].elementsEqual(b[(i + 1)...]) { return true }
            // Two neighboring letters swapped.
            return i + 1 < a.count && a[i] == b[i + 1] && a[i + 1] == b[i]
                && a[(i + 2)...].elementsEqual(b[(i + 2)...])
        }
        return a.count > b.count ? a[(i + 1)...].elementsEqual(b[i...]) : a[i...].elementsEqual(b[(i + 1)...])
    }
}
