import CoreGraphics
import Foundation
import Testing
@testable import LookseeCore

private func image(
    _ id: Int64, _ summary: String = "", text: String = "", name: String = "IMG_1.png",
    screenshot: Bool = false, created: Date = .now
) -> ImageRecord {
    ImageRecord(
        id: id, path: "/tmp/library/\(name)", modified: created, created: created, isScreenshot: screenshot,
        stage: .described, lines: text.isEmpty ? [] : [TextLine(text: text, box: .zero)], summary: summary
    )
}

@Suite struct SearchTests {
    private func search(_ text: String, in records: [ImageRecord], kind: Query.Kind = .any) async -> [Int64] {
        let index = SearchIndex()
        await index.add(records)
        return await index.search(Query(text), kind: kind).map(\.id)
    }

    @Test func `finds text inside an image`() async {
        let found = await search("booking reference", in: [
            image(1, text: "Booking reference QX7R2P"), image(2, "A dog on a beach"),
        ])
        #expect(found == [1])
    }

    @Test(arguments: ["receipts", "recei", "reciept", "RECEIPT"])
    func `forgives plurals, unfinished words, typos and capitals`(query: String) async {
        #expect(await search(query, in: [image(1, "A coffee shop receipt"), image(2, "A blue car")]) == [1])
    }

    @Test(arguments: ["a call", "calls", "fall"])
    func `does not correct real words`(query: String) async {
        #expect(await search(query, in: [image(1, "A yellow tennis ball")]).isEmpty)
    }

    @Test func `a color alone is not a match`() async {
        let found = await search("red rose", in: [image(1, "A map with a red dot"), image(2, "A rose in a garden"), image(3, "A red rose")])
        #expect(found == [3, 2])
        #expect(await search("red", in: [image(1, "A map with a red dot")]) == [1])
    }

    @Test func `ignores how a description is phrased`() async {
        #expect(await search("a call", in: [image(1, "A receipt from a shop called Blue Door")]).isEmpty)
        #expect(await search("a call", in: [image(1, "A video call with four people")]) == [1])
    }

    @Test func `understands related words`() async {
        #expect(await search("puppy", in: [image(1, "A small dog on grass"), image(2, "A bar chart")]).first == 1)
    }

    @Test func `does not match related words in visible text`() async {
        #expect(await search("puppy", in: [image(1, text: "Dog Street 12")]).isEmpty)
    }

    @Test func `matches Arabic with and without the article`() async {
        #expect(await search("القهوة", in: [image(1, text: "قهوة عربية"), image(2, text: "حليب")]) == [1])
    }

    @Test func `filters by kind`() async {
        let records = [image(1, "A map", screenshot: true), image(2, "A map")]
        #expect(await search("map", in: records, kind: .photos) == [2])
        #expect(await search("map", in: records, kind: .screenshots) == [1])
    }

    @Test func `replaces an image instead of keeping the old words`() async {
        let index = SearchIndex()
        await index.add([image(1, "A red car")])
        await index.add([image(1, "A green tree")])
        #expect(await index.search(Query("car")).isEmpty)
        #expect(await index.search(Query("tree")).count == 1)
        await index.remove([1])
        #expect(await index.search(Query("tree")).isEmpty)
    }

    @Test func `ignores names that say nothing`() {
        #expect(SearchIndex.isGeneric("Screenshot 2026-03-12 at 12.24.02.png"))
        #expect(!SearchIndex.isGeneric("kitchen plan.png"))
    }

    @Test func `points at the matching line`() {
        var record = image(1)
        record.lines = [TextLine(text: "Total $14.75", box: .zero), TextLine(text: "Flat white", box: .zero)]
        #expect(SearchIndex.matchingLines(in: record, for: Query("total")).map(\.text) == ["Total $14.75"])
    }
}

@Suite struct QueryTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 5, day: 20, hour: 12))! }
    private func query(_ text: String) -> Query { Query(text, now: now, calendar: calendar) }

    @Test func `drops filler words`() {
        #expect(query("the picture of my red car").words == ["red", "car"])
    }

    @Test(arguments: ["a", "the", "a picture of", "c", " "])
    func `waits for something to search for`(text: String) {
        #expect(query(text).isEmpty)
    }

    @Test(arguments: ["receipt yesterday", "receipt from last week", "receipt in march", "receipt march 2025", "receipt from 2024"])
    func `reads dates`(text: String) {
        let query = query(text)
        #expect(query.words == ["receipt"])
        #expect(query.dates != nil)
    }

    @Test func `a month still to come means last year`() throws {
        let dates = try #require(query("trip in october").dates)
        #expect(calendar.component(.year, from: dates.lowerBound) == 2025)
    }

    @Test func `does not mistake ordinary words for months`() {
        #expect(query("protest march").dates == nil)
    }

    @Test func `treats screenshot as a hint`() {
        let query = query("screenshot of a map")
        #expect(query.words == ["map"] && query.prefersScreenshots)
        #expect(self.query("screenshot").words == ["screenshot"])
    }
}

@Suite struct StoreTests {
    @Test func `survives a round trip and updates in place`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(at: folder.appending(path: "library.sqlite"))
        var record = image(0, "A cat", text: "Meow")
        record.keywords = ["cat", "pet"]
        let saved = try await store.save([record])
        var again = try #require(saved.first)
        again.summary = "Two cats"
        try await store.save([again])
        let all = try await store.all()
        #expect(all.count == 1)
        #expect(all.first?.summary == "Two cats")
        #expect(all.first?.keywords == ["cat", "pet"])
        #expect(all.first?.text == "Meow")
        #expect(all.first?.id == again.id)
        try await store.delete([again.id])
        #expect(try await store.all().isEmpty)
    }
}

@Suite struct LookTests {
    /// A made-up world of three directions: calls, tables, and names.
    private static func vector(_ parts: [Int: Float]) -> [Float] {
        let raw = (0..<Looker.size).map { parts[$0] ?? 0 }
        let length = raw.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return raw.map { $0 / length }
    }

    private static func packed(_ vector: [Float]) -> Data { vector.map(Float16.init).withUnsafeBufferPointer { Data(buffer: $0) } }

    private let calls = vector([0: 1]), tables = vector([1: 1]), name = vector([2: 1])

    private func index() async -> SearchIndex {
        let everyday = (3..<40).flatMap { Self.vector([$0: 1]) }
        let index = SearchIndex(concepts: calls + tables + everyday, names: name)
        var call = image(1), table = image(2, text: "Video Call"), person = image(3)
        call.look = Self.packed(Self.vector([0: 1, 5: 0.1]))
        table.look = Self.packed(Self.vector([1: 1, 6: 0.1]))
        person.look = Self.packed(Self.vector([2: 1, 7: 0.1]))
        await index.add([call, table, person])
        return index
    }

    @Test func `what a picture shows beats the same words written in another`() async {
        #expect(await index().search(Query("video call"), imagined: calls).map(\.id) == [1, 2])
    }

    @Test func `a name is only looked for in words`() async {
        #expect(await index().search(Query("karim"), imagined: name).isEmpty)
    }

    @Test func `works without a picture model`() async {
        #expect(await index().search(Query("video call")).map(\.id) == [2])
    }

    @Test func `splits words the way the model learned them`() throws {
        let models = URL(filePath: #filePath).appending(path: "../../../../App/Resources/Models/LookWords.txt").standardized
        let tokenizer = try Tokenizer(merges: models)
        #expect(tokenizer.encode("a red rose") == [49406, 320, 736, 3568, 49407])
        #expect(tokenizer.encode("Video call!") == [49406, 1455, 1620, 256, 49407])
        #expect(tokenizer.encode(String(repeating: "rose ", count: 200)).count == Tokenizer.length)
    }

    @Test func `finds hyphenated words written together`() async {
        let index = SearchIndex()
        await index.add([image(1, text: "Guest Wi\u{2011}Fi password")])
        #expect(await index.search(Query("wifi")).map(\.id) == [1])
    }
}
