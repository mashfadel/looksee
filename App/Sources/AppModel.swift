import AppKit
import LookseeCore
import SwiftUI

@Observable
final class AppModel {
    // MARK: Library

    private(set) var records: [Int64: ImageRecord] = [:]
    /// Every image, newest first.
    @ObservationIgnored private var library: [Int64] = []
    private(set) var progress = Indexer.Progress() {
        didSet { if progress.phase != oldValue.phase { phaseStart = (.now, progress.done) } }
    }
    @ObservationIgnored private var phaseStart = (date: Date.now, done: 0)
    private(set) var isLoaded = false
    var places: [Place] { didSet { savePlaces() } }
    var needsWelcome: Bool
    let describer = Describer().status

    // MARK: Search

    var text = "" { didSet { if text != oldValue { search() } } }
    private(set) var query = Query("")
    private(set) var shown: [Int64] = []
    var isSearching: Bool { !query.isEmpty }
    /// True when showing the newest images without a search.
    var isBrowsing = false { didSet { if isBrowsing != oldValue, text.isEmpty { search() } } }

    // MARK: Viewing

    var isPresented = false
    var availableHeight: CGFloat = ComposerView.tallest
    /// How tall the glass is right now, to tell clicks on it from clicks beside it.
    @ObservationIgnored var glassHeight: CGFloat = ComposerView.fieldHeight
    /// True while macOS may be asking about folders, so its own dialogs don't close the composer.
    private(set) var isAskingForFolders = false
    private(set) var selection: Int64?
    /// True once the arrow keys have been used to walk through the images.
    private(set) var hasMoved = false
    private(set) var isEnlarged = false
    /// What was just copied, for a brief confirmation.
    private(set) var copied: Copied?
    private(set) var focusRequests = 0
    @ObservationIgnored var layout = WallLayout()

    enum Copied { case image, text }
    enum Direction { case up, down, left, right }

    /// Called once macOS is done asking about folders.
    @ObservationIgnored var onFoldersReady: (() -> Void)?

    @ObservationIgnored let thumbnails: Thumbnails
    @ObservationIgnored private let index: SearchIndex
    @ObservationIgnored private let looker: Looker
    /// The last search as numbers, to run it again when new images arrive.
    @ObservationIgnored private var imagined: (phrase: String, look: [Float])?
    /// Results that came in while an image was open. They wait until it is closed.
    @ObservationIgnored private var held: [Int64]?
    /// True once the person has pointed at or opened a result, after which the images stay where they are.
    @ObservationIgnored private var isInUse = false
    @ObservationIgnored private var restingPointer = NSPoint.zero
    @ObservationIgnored private let translator = Translator()
    @ObservationIgnored private let indexer: Indexer
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Set until the current search has shown its final results, so library updates don't interrupt it.
    private(set) var isAnswering = false
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var waiting: [Int64: ImageRecord] = [:]
    @ObservationIgnored private let isTest: Bool

    init() {
        let data = Testing.value("LOOKSEE_DATA").map { URL(filePath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "Looksee")
        let store: Store
        do {
            store = try Store(at: data.appending(path: "library.sqlite"))
        } catch {
            fatalError("Looksee could not open its library at \(data.path): \(error)")
        }
        do {
            looker = try Looker(folder: Bundle.main.resourceURL!)
        } catch {
            fatalError("Looksee is missing its models: \(error)")
        }
        index = SearchIndex(looker: looker)
        let indexer = Indexer(store: store, index: index, thumbnails: data.appending(path: "thumbnails"), looker: looker)
        self.indexer = indexer
        thumbnails = Thumbnails { indexer.thumbnail(for: $0) }

        if let folders = Testing.value("LOOKSEE_FOLDERS") {
            isTest = true
            places = folders.split(separator: ":").map { Place(path: String($0), isOn: true) }
            needsWelcome = Testing.value("LOOKSEE_WELCOME") != nil
        } else {
            isTest = false
            let saved = UserDefaults.standard.data(forKey: "places").flatMap { try? JSONDecoder().decode([Place].self, from: $0) }
            places = saved ?? Place.defaults(everything: false)
            needsWelcome = saved == nil
        }

        Task { await listen() }
        watcher = FolderWatcher { [weak self] in self?.refresh() }
        if !needsWelcome { startLooking() }
    }

    func start(everything: Bool) {
        if !isTest { places = Place.defaults(everything: everything) }
        isAskingForFolders = true
        withAnimation(.smooth(duration: 0.6)) { needsWelcome = false }
        startLooking()
    }

    func startLooking() {
        watcher?.watch(activeFolders)
        refresh()
    }

    func add(_ folder: URL) {
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        if let index = places.firstIndex(where: { $0.path == path }) { places[index].isOn = true }
        else { places.append(Place(path: path, isOn: true)) }
        startLooking()
    }

    private var activeFolders: [URL] { places.filter(\.isOn).map(\.url) }

    private func refresh() {
        let folders = activeFolders
        Task { await indexer.update(folders: folders) }
    }

    private func savePlaces() {
        guard !isTest, let data = try? JSONEncoder().encode(places) else { return }
        UserDefaults.standard.set(data, forKey: "places")
    }

    // MARK: Library updates

    private func listen() async {
        for await event in indexer.events {
            switch event {
            case .loaded(let all):
                records = Dictionary(uniqueKeysWithValues: all.filter { $0.stage > .found }.map { ($0.id, $0) })
                sortLibrary()
                isLoaded = true
                search(animated: false)
            case .updated(let changed):
                for record in changed { waiting[record.id] = record }
                scheduleFlush()
            case .removed(let ids):
                for id in ids {
                    records[id] = nil
                    waiting[id] = nil
                    thumbnails.forget(id)
                }
                sortLibrary()
                search(animated: true, isUpdate: true)
            case .progress(let progress):
                self.progress = progress
                if isAskingForFolders, progress.phase != .looking {
                    isAskingForFolders = false
                    if isPresented { onFoldersReady?() }
                }
            }
        }
    }

    /// Indexing can finish dozens of images a second. Showing them in small groups keeps the wall calm.
    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            let isNew = waiting.keys.contains { records[$0] == nil }
            for (id, record) in waiting {
                if let old = records[id], old.modified != record.modified { thumbnails.forget(id) }
            }
            records.merge(waiting) { $1 }
            waiting = [:]
            flushTask = nil
            if isNew { sortLibrary() }
            if isNew || isSearching { search(animated: true, isUpdate: true) }
        }
    }

    /// A few images at random, preferring recent ones.
    func sample(_ count: Int) -> [Int64] { Array(library.prefix(300).shuffled().prefix(count)) }

    private func sortLibrary() {
        library = records.values.sorted { ($0.created, $0.id) > ($1.created, $1.id) }.map(\.id)
    }

    // MARK: Searching

    private func search(animated: Bool = true, isUpdate: Bool = false) {
        if isUpdate, isAnswering {
            showEarly()
            return
        }
        searchTask?.cancel()
        isAnswering = false
        let text = text
        if !isUpdate {
            isInUse = false
            restingPointer = NSEvent.mouseLocation
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            query = Query("")
            show(isBrowsing ? library : [], animated: animated, keepsSelection: isUpdate)
            return
        }
        let query = Query(text)
        if !isUpdate { self.query = query }
        guard !query.isEmpty else {
            // "a" is the start of a longer search. Wait for the rest.
            show([], animated: animated)
            return
        }
        // Set right away, so something happens on the first keystroke even while the Mac is busy.
        isAnswering = !isUpdate
        if !isUpdate { Task { await indexer.makeRoomForSearch() } }
        searchTask = Task {
            let quick = await index.search(query, imagined: imagine(query.phrase))
            guard !Task.isCancelled else { return }

            var ids = quick.map(\.id)
            if Translator.isNeeded(for: text) {
                if !isUpdate { show(ids, animated: animated) }
                if let english = await translator.english(for: text, isRepeat: isUpdate) {
                    let query = Query(english)
                    let more = await index.search(query, imagined: imagine(query.phrase)).map(\.id)
                    // Words visible in the image, in the language that was typed, still come first.
                    ids += more.filter { [known = Set(ids)] in !known.contains($0) }
                }
                guard !Task.isCancelled else { return }
            }
            // Before the results, so the status line never draws them as still being searched.
            isAnswering = false
            show(ids, animated: animated, keepsSelection: isUpdate)
        }
    }

    /// Images that arrive during a search don't wait for it to finish when there is nothing on screen yet.
    private func showEarly() {
        guard shown.isEmpty, !query.isEmpty else { return }
        let query = query
        Task {
            let hits = await index.search(query, imagined: imagine(query.phrase))
            if isAnswering, self.query == query, shown.isEmpty { show(hits.map(\.id), animated: true) }
        }
    }

    private func imagine(_ phrase: String) async -> [Float] {
        if let imagined, imagined.phrase == phrase { return imagined.look }
        guard !Translator.isNeeded(for: phrase), let look = try? await looker.imagine(phrase) else { return [] }
        imagined = (phrase, look)
        return look
    }

    private func show(_ ids: [Int64], animated: Bool, keepsSelection: Bool = false) {
        var ids = ids.filter { records[$0] != nil }
        if keepsSelection, isEnlarged {
            held = ids
            return
        }
        held = nil
        if keepsSelection, isInUse {
            // Don't move images from under the pointer. New ones join at the end.
            let new = Set(ids), old = Set(shown)
            ids = shown.filter(new.contains) + ids.filter { !old.contains($0) }
        }
        let keeps = keepsSelection && (isInUse || hasMoved) && selection.map(ids.contains) == true
        guard ids != shown || !keeps else { return }
        withAnimation(animated ? .spring(duration: 0.42, bounce: 0.1) : nil) {
            shown = ids
            if !keeps {
                selection = ids.first
                hasMoved = false
                isEnlarged = false
            }
        }
    }

    /// Whether every image found so far can be searched. Descriptions added later only refine the order.
    var hasSeenEverything: Bool { isLoaded && progress.phase != .glancing && (progress.phase != .looking || !records.isEmpty) }

    /// Time left in the current phase, once there is enough to go on.
    var timeLeft: Duration? {
        let done = progress.done - phaseStart.done
        guard done >= 8, progress.total > progress.done else { return nil }
        let perImage = Date.now.timeIntervalSince(phaseStart.date) / Double(done)
        return .seconds(perImage * Double(progress.total - progress.done))
    }

    // MARK: Viewing

    var selected: ImageRecord? { selection.flatMap { records[$0] } }

    func focusSearch() { focusRequests += 1 }

    func browse() {
        guard text.isEmpty else { return }
        isBrowsing = true
    }

    func select(_ id: Int64) {
        selection = id
        isInUse = true
    }

    /// The pointer moved over the images.
    func touch() {
        // An image that appears under a resting pointer doesn't count.
        let point = NSEvent.mouseLocation
        if hypot(point.x - restingPointer.x, point.y - restingPointer.y) > 4 { isInUse = true }
    }

    func enlarge(_ isOn: Bool) {
        guard selection != nil else { return }
        withAnimation(.spring(duration: 0.36, bounce: 0.08)) { isEnlarged = isOn }
        if isOn { isInUse = true } else if let held { show(held, animated: true, keepsSelection: true) }
    }

    func move(_ direction: Direction) {
        guard let selection, let index = shown.firstIndex(of: selection) else { return }
        let next = switch direction {
        case .left: index - 1
        case .right: index + 1
        case .up: isEnlarged ? index - 1 : layout.neighbor(of: index, rows: -1) ?? index
        case .down: isEnlarged ? index + 1 : layout.neighbor(of: index, rows: 1) ?? index
        }
        hasMoved = true
        isInUse = true
        guard shown.indices.contains(next) else { return }
        withAnimation(.smooth(duration: 0.18)) { self.selection = shown[next] }
    }

    func copyImage(_ record: ImageRecord) {
        Actions.copyImage(record)
        confirm(.image)
    }

    func copyText(_ record: ImageRecord) {
        Actions.copyText(record)
        confirm(.text)
    }

    private func confirm(_ what: Copied) {
        withAnimation(.snappy) { copied = what }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(.snappy) { if copied == what { copied = nil } }
        }
    }
}
