import Foundation
import LookseeCore

// looksee-cli index <data folder> <image folder>...
// looksee-cli search <data folder> <query>...
let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3 || arguments.first == "look" && arguments.count == 2 else {
    print("usage: looksee-cli index|search <data folder> <image folder or query>...")
    exit(2)
}
let data = URL(filePath: arguments[1])
let store = try Store(at: data.appending(path: "library.sqlite"))
// LOOKSEE_MODELS: a folder with the compiled models. Without it, only words are searched.
let looker = try ProcessInfo.processInfo.environment["LOOKSEE_MODELS"].map { try Looker(folder: URL(filePath: $0)) }
let index = SearchIndex(looker: looker)

func isWritten(text: String, contains words: [String]) -> Bool { words.allSatisfy { text.localizedCaseInsensitiveContains($0) } }

func imagined(_ query: Query) async throws -> [Float] { try await looker?.imagine(query.phrase) ?? [] }

switch arguments[0] {
case "index", "read":
    let indexer = Indexer(store: store, index: index, thumbnails: data.appending(path: "thumbnails"), looker: looker)
    let clock = ContinuousClock()
    let start = clock.now
    let printer = Task {
        var phase = Indexer.Progress.Phase.idle
        var hasDescription = false
        for await event in indexer.events {
            if case .updated(let records) = event, !hasDescription, records.contains(where: { !$0.summary.isEmpty }) {
                hasDescription = true
                print("first description at", clock.now - start)
            }
            if case .progress(let progress) = event, progress.phase != phase {
                phase = progress.phase
                print(phase, "at", clock.now - start)
            }
        }
    }
    await indexer.update(folders: arguments.dropFirst(2).map { URL(filePath: $0) }, describing: arguments[0] == "index")
    await indexer.waitUntilDone()
    printer.cancel()
    let records = try await store.all()
    print("total", clock.now - start, "images", records.count)
    for record in records.sorted(by: { $0.path < $1.path }) {
        print("\(record.fileName) [\(record.stage)] \(record.tags.prefix(4)) lines:\(record.lines.count)\n   \(record.summary)\n   \(record.keywords.joined(separator: ", "))")
    }
case "look":
    // Looks at every image again from its thumbnail, for trying another model.
    let all = try await store.all().filter { $0.stage != .found && $0.stage != .unreadable }
    let start = ContinuousClock.now
    for batch in stride(from: 0, to: all.count, by: 256).map({ all[$0..<min($0 + 256, all.count)] }) {
        let seen = await withTaskGroup(of: ImageRecord?.self) { group in
            for record in batch {
                group.addTask {
                    guard let image = ImageReader.downsample(data.appending(path: "thumbnails/\(record.id).heic"), to: 448),
                          let look = try? await looker?.look(at: image) else { return nil }
                    var record = record
                    record.look = look
                    return record
                }
            }
            var seen: [ImageRecord] = []
            for await record in group { if let record { seen.append(record) } }
            return seen
        }
        try await store.save(seen)
    }
    print("looked at", all.count, "in", ContinuousClock.now - start)
case "surprise":
    // How clearly a library shows each phrase, as numbers only.
    await index.add(try await store.all())
    for text in arguments.dropFirst(2) {
        let sorted = await index.surprises(for: try await looker!.imagine(text)).sorted(by: >)
        guard !sorted.isEmpty else { print("\(text): no images yet"); continue }
        let middle = sorted[sorted.count / 2], spread = sorted[sorted.count / 6] - middle
        func at(_ index: Int) -> String { String(format: "%.1f", sorted[min(index, sorted.count - 1)]) }
        print(text.padding(toLength: 26, withPad: " ", startingAt: 0), "top", at(0), "10th", at(9), "100th", at(99), "1000th", at(999),
              "middle", String(format: "%.1f±%.2f", middle, spread), "top in spreads", String(format: "%.1f", (sorted[0] - middle) / spread))
    }
case "search":
    let records = try await store.all()
    await index.add(records)
    let names = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.fileName) })
    for text in arguments.dropFirst(2) where text != "--numbers" {
        let clock = ContinuousClock()
        let start = clock.now
        let hits = try await index.search(Query(text), imagined: imagined(Query(text)))
        print("\"\(text)\" \(hits.count) hits in \(clock.now - start)")
        if arguments.contains("--numbers") {
            // For trying a private library without showing what is in it.
            let written = Dictionary(uniqueKeysWithValues: records.map { ($0.id, isWritten(text: $0.text, contains: Query(text).words)) })
            print("   first 40: \(hits.prefix(40).count { written[$0.id] == true }) have the words written in them, scores \(hits.first?.score ?? 0) to \(hits.prefix(40).last?.score ?? 0)")
            continue
        }
        for hit in hits.prefix(5) { print("   \(String(format: "%.2f", hit.score)) \(names[hit.id] ?? "?")") }
    }
case "eval":
    // Each line of the file: a query, a tab, and a pattern the right file name matches.
    let records = try await store.all()
    await index.add(records)
    let names = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.fileName) })
    let translator = Translator()
    var first = 0, topThree = 0, total = 0
    for line in try String(contentsOf: URL(filePath: arguments[2]), encoding: .utf8).split(separator: "\n") {
        let parts = line.split(separator: "\t").map(String.init)
        let wanted = try Regex(parts[1])
        // Like the app: matches in the language that was typed, then English ones.
        var hits: [String] = []
        for text in [parts[0], await translator.english(for: parts[0])].compactMap(\.self) {
            let query = Query(text)
            let look = Translator.isNeeded(for: text) ? [] : try await imagined(query)
            hits += await index.search(query, imagined: look).compactMap { names[$0.id] }.filter { [hits] in !hits.contains($0) }
        }
        let rank = hits.firstIndex { $0.contains(wanted) }.map { $0 + 1 }
        total += 1
        if rank == 1 { first += 1 }
        if let rank, rank <= 3 { topThree += 1 }
        if rank != 1 { print("\(parts[0]): rank \(rank.map(String.init) ?? "none") of \(hits.count), top \(hits.first ?? "-")") }
    }
    print("first \(first)/\(total), top three \(topThree)/\(total)")
default: exit(2)
}
