import Accelerate
import Foundation
import NaturalLanguage

/// An in-memory index over every image. Matches what pictures show, and words: exact, unfinished, misspelled or related.
public actor SearchIndex {
    public struct Hit: Sendable, Identifiable, Equatable {
        public let id: Int64
        public let score: Float
    }

    private struct Entry {
        let id: Int64
        let created: Date
        let isScreenshot: Bool
        let prominence: Float
        let phrase: String
        var isLive = true
    }

    /// How strongly a term belongs to an image: as text visible in it, and as part of its meaning.
    private struct Posting {
        let entry: Int32
        var text: Float
        var meaning: Float
    }

    private var entries: [Entry] = []
    private var slots: [Int64: Int32] = [:]
    private var postings: [String: [Posting]] = [:]
    private lazy var related = NLEmbedding.wordEmbedding(for: .english)
    private var relatedCache: [String: [(term: String, weight: Float)]] = [:]

    /// What each picture looks like, one row of ``Looker/size`` numbers per picture.
    private var looks: [Float] = []
    private var rows: [Int64: Int] = [:]
    private var rowIDs: [Int64] = []
    /// How much each picture resembles everyday phrases in general: the average and the spread.
    private var usual: [(mean: Float, spread: Float)] = []
    private let concepts: [Float]
    private let names: [Float]

    /// - Parameter looker: Needed to search by what pictures show.
    public init(looker: Looker? = nil) {
        self.init(concepts: looker?.concepts ?? [], names: looker?.names ?? [])
    }

    init(concepts: [Float], names: [Float]) {
        self.concepts = concepts
        self.names = names
    }

    public var count: Int { slots.count }

    // MARK: Building

    public func add(_ records: [ImageRecord]) {
        for record in records { add(record) }
    }

    public func remove(_ ids: [Int64]) {
        for id in ids {
            if let slot = slots.removeValue(forKey: id) { entries[Int(slot)].isLive = false }
        }
    }

    private func add(_ record: ImageRecord) {
        remove([record.id])
        guard record.stage > .found, record.stage != .unreadable else { return }

        var weights: [String: (text: Float, meaning: Float)] = [:]
        func note(_ text: String, meaning: Float) {
            for word in Words.split(text) where !Words.ignored.contains(word) && !Self.wording.contains(word) {
                weights[Words.stem(word), default: (0, 0)].meaning = max(weights[Words.stem(word)]?.meaning ?? 0, meaning)
            }
        }
        // One word among hundreds says less about an image than one of a few.
        let prominence = Self.prominence(lines: record.lines.count)
        for line in record.lines {
            for term in Words.writtenTerms(line.text) { weights[term, default: (0, 0)].text = prominence }
        }
        note(record.summary, meaning: 1)
        for keyword in record.keywords { note(keyword, meaning: 0.9) }
        // The tagger is a good first guess, but the description knows better once it exists.
        for tag in record.tags { note(tag, meaning: record.summary.isEmpty ? 0.85 : 0.6) }
        note(record.isScreenshot ? "screenshot" : "", meaning: 0.5)
        if !Self.isGeneric(record.fileName) {
            note((record.fileName as NSString).deletingPathExtension, meaning: 0.9)
        }
        note(record.url.deletingLastPathComponent().lastPathComponent, meaning: 0.35)

        addLook(record)
        let slot = Int32(entries.count)
        entries.append(Entry(
            id: record.id, created: record.created, isScreenshot: record.isScreenshot,
            prominence: prominence,
            phrase: " " + Words.split(record.text).joined(separator: " ") + " "
        ))
        slots[record.id] = slot
        for (term, weight) in weights {
            postings[term, default: []].append(Posting(entry: slot, text: weight.text, meaning: weight.meaning))
        }
    }

    private func addLook(_ record: ImageRecord) {
        guard !concepts.isEmpty, !record.look.isEmpty else { return }
        let look = Looker.unpack(record.look)
        let likeness = Self.multiply(concepts, by: look)
        let mean = vDSP.mean(likeness)
        let spread = max(0.01, (vDSP.meanSquare(likeness) - mean * mean).squareRoot())
        if let row = rows[record.id] {
            looks.replaceSubrange(row * Looker.size..<(row + 1) * Looker.size, with: look)
            usual[row] = (mean, spread)
        } else {
            rows[record.id] = rowIDs.count
            rowIDs.append(record.id)
            looks += look
            usual.append((mean, spread))
        }
    }

    /// One dot product per row.
    private static func multiply(_ matrix: [Float], by vector: [Float]) -> [Float] {
        let count = matrix.count / Looker.size
        var result = [Float](repeating: 0, count: count)
        vDSP_mmul(matrix, 1, vector, 1, &result, 1, vDSP_Length(count), 1, vDSP_Length(Looker.size))
        return result
    }

    /// Pictures that show the words, with how surely, and whether the library clearly has some, 0...1.
    private func seen(_ imagined: [Float]) -> (strengths: [Int32: Float], clarity: Float) {
        guard !rowIDs.isEmpty, imagined.count == Looker.size else { return ([:], 0) }
        // Names and codes sit closer to other names than to anything that can be pictured.
        let known = vDSP.maximum(Self.multiply(concepts, by: imagined)) - vDSP.maximum(Self.multiply(names, by: imagined))
        guard known > 0 else { return ([:], 0) }

        let surprises = surprises(for: imagined)
        // In a large library the clearest examples are much clearer than chance, so ask for something close to them.
        let bar = max(2.6, vDSP.maximum(surprises) - 1.8)
        var strengths: [Int32: Float] = [:]
        for (row, surprise) in surprises.enumerated() where surprise > bar {
            guard let slot = slots[rowIDs[row]] else { continue }
            strengths[slot] = 0.5 + 0.35 * min(1, (surprise - 2.5) / 1.5) + 0.1 * max(0, surprise - 4)
        }
        // One in thousands can be a fluke, so a large library has to have several.
        let several = 1 + surprises.count / 5000
        let clearest = surprises.sorted(by: >).prefix(several).last ?? 0
        return (strengths, min(1, known * 10) * min(1, max(0, (clearest - 2.9) / 2)))
    }

    /// How much better a phrase fits each picture than everyday phrases do, in spreads.
    public func surprises(for imagined: [Float]) -> [Float] {
        Self.multiply(looks, by: imagined).enumerated().map { ($1 - usual[$0].mean) / usual[$0].spread }
    }

    private static let colors: Set<String> = [
        "red", "blue", "green", "yellow", "orange", "purple", "pink", "brown", "black", "white", "gray", "grey", "dark", "light",
    ]

    private static func prominence(lines: Int) -> Float { max(0.55, 0.95 - 0.09 * log2(Float(max(8, lines)) / 8)) }

    /// How descriptions are phrased rather than what they say. "A shop called Blue Door" is not about a call.
    private static let wording: Set<String> = ["called", "named", "titled", "labeled", "showing", "shown", "shows", "featuring"]

    /// "Screenshot 2026-03-12 at 12.24.png" and "IMG_1234.heic" say nothing about what is inside.
    static func isGeneric(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return ["screenshot", "screen shot", "img_", "img-", "dsc", "cleanshot", "pxl_", "image", "photo-", "لقطة"]
            .contains(where: lowered.hasPrefix)
    }

    // MARK: Searching

    /// - Parameter imagined: What the query would look like as a picture, from ``Looker/imagine(_:)``.
    public func search(
        _ query: Query, kind: Query.Kind = .any, imagined: [Float] = [], now: Date = .now
    ) -> [Hit] {
        func passes(_ entry: Entry) -> Bool {
            guard entry.isLive else { return false }
            if let dates = query.dates, !dates.contains(entry.created) { return false }
            return switch kind {
            case .any: true
            case .screenshots: entry.isScreenshot
            case .photos: !entry.isScreenshot
            }
        }

        guard !query.words.isEmpty else {
            guard query.dates != nil else { return [] }
            return entries.filter(passes).sorted { $0.created > $1.created }.map { Hit(id: $0.id, score: 1) }
        }

        var totals: [Int32: Float] = [:]
        /// The part of each total that comes from text visible in the image rather than from what it is about.
        var fromText: [Int32: Float] = [:]
        var possible: Float = 0
        let live = Float(max(slots.count, 1))

        for (position, word) in query.words.enumerated() {
            let matches = match(word, isLast: position == query.words.count - 1)
            var best: [Int32: Float] = [:]
            var isText: [Int32: Bool] = [:]
            for match in matches {
                for posting in postings[match.term] ?? [] {
                    let strength = max(posting.text * match.textWeight, posting.meaning * match.weight)
                    if strength > best[posting.entry] ?? 0 {
                        best[posting.entry] = strength
                        isText[posting.entry] = posting.text * match.textWeight > posting.meaning * match.weight
                    }
                }
            }
            // Rare words say more than common ones.
            var rarity = 0.35 + log(1 + live / Float(best.count + 1)) / log(2 + live)
            // In "red rose", an image of anything red is not half a match.
            if query.words.count > 1, Self.colors.contains(word) { rarity *= 0.4 }
            possible += rarity
            for (entry, strength) in best {
                totals[entry, default: 0] += strength * rarity
                if isText[entry] == true { fromText[entry, default: 0] += strength * rarity }
            }
        }

        let phrase = query.words.count > 1 ? " " + query.words.joined(separator: " ") : nil
        var scores = totals.mapValues { $0 / possible }.filter { $0.value > 0.3 }
        if let phrase {
            for slot in scores.keys where entries[Int(slot)].phrase.contains(phrase) {
                scores[slot]! += 0.25 * entries[Int(slot)].prominence
            }
        }
        let written = scores
        let (seen, clarity) = seen(imagined)
        // When the library clearly has pictures of it, the same words merely written somewhere are a weaker match:
        // "video call" means a call before it means a page with a Video Call button. Not so with a name or number in it.
        if clarity > 0, query.words.allSatisfy(isEnglish) {
            for (slot, text) in fromText {
                guard let score = scores[slot], let total = totals[slot] else { continue }
                scores[slot] = score * (1 - 0.6 * clarity * (text / total) * (1 - min(1, seen[slot] ?? 0)))
            }
        }
        // Words and picture agreeing beats either alone.
        scores.merge(seen) { max($0, $1) + 0.5 * min($0, $1) }
        var hits: [Hit] = []
        /// Exact words can end up further down, but they never drop out.
        var kept: Set<Int64> = []
        for (slot, base) in scores {
            let entry = entries[Int(slot)]
            guard passes(entry) else { continue }
            var score = base
            if query.prefersScreenshots, entry.isScreenshot { score += 0.15 }
            let days = max(0, now.timeIntervalSince(entry.created) / 86_400)
            score += 0.04 * Float(exp(-days / 60))
            hits.append(Hit(id: entry.id, score: score))
            if written[slot] ?? 0 > 0.8 { kept.insert(entry.id) }
        }
        hits.sort { ($0.score, $0.id) > ($1.score, $1.id) }
        guard let top = hits.first?.score else { return [] }
        return hits.filter { $0.score >= top * 0.55 || kept.contains($0.id) }
    }

    /// A term to look up. `textWeight` is lower for related words: "dog" says something about a picture described
    /// with "puppy", but little about one that happens to contain the letters "dog".
    private typealias Match = (term: String, weight: Float, textWeight: Float)

    private func match(_ word: String, isLast: Bool) -> [Match] {
        let stem = Words.stem(word)
        var matches: [Match] = [(stem, 1, 1)]

        // While typing, the last word is probably unfinished.
        if isLast, word.count >= 2 {
            for term in postings.keys where term != stem && term.hasPrefix(word) {
                let weight: Float = word.count >= 4 ? 0.85 : 0.7
                matches.append((term, weight, weight))
            }
        }
        for term in relatedTerms(to: word) where postings[term.term] != nil {
            matches.append((term.term, term.weight, 0))
        }
        // Only a word that isn't English can be a typo. "call" is not a misspelled "ball".
        if word.count >= 5, matches.allSatisfy({ postings[$0.term] == nil }), !isEnglish(word) {
            let target = Array(stem.utf8)
            for term in postings.keys where term.utf8.first == target.first && abs(term.utf8.count - target.count) <= 1 {
                if Words.isOneEditApart(target, Array(term.utf8)) { matches.append((term, 0.7, 0.7)) }
            }
        }
        return matches
    }

    private func isEnglish(_ word: String) -> Bool { related?.contains(word) ?? false }

    private func relatedTerms(to word: String) -> [(term: String, weight: Float)] {
        if let cached = relatedCache[word] { return cached }
        let own = Words.stem(word)
        var weights: [String: Float] = [:]
        for (neighbor, distance) in related?.neighbors(for: word, maximumCount: 40, distanceType: .cosine) ?? [] {
            let weight = Float(min(0.75, max(0, 1.45 - distance)))
            let term = Words.stem(neighbor)
            if weight > 0.4, term != own { weights[term] = max(weights[term] ?? 0, weight) }
        }
        let result = weights.map { (term: $0.key, weight: $0.value) }
        relatedCache[word] = result
        return result
    }

    // MARK: Explaining

    /// The lines of text in an image that contain a word from the query, for highlighting.
    public nonisolated static func matchingLines(in record: ImageRecord, for query: Query) -> [TextLine] {
        guard !query.words.isEmpty else { return [] }
        let stems = Set(query.words.map(Words.stem))
        let last = query.words.last.flatMap { $0.count >= 3 ? $0 : nil }
        let scored = record.lines.map { line -> (TextLine, Int) in
            let split = Words.split(line.text)
            var found = stems.intersection(split.map(Words.stem)).count
            if found == 0, let last, split.contains(where: { $0.hasPrefix(last) }) { found = 1 }
            return (line, found)
        }
        guard let most = scored.map(\.1).max(), most > 0 else { return [] }
        return scored.filter { $0.1 == most }.prefix(6).map(\.0)
    }
}
