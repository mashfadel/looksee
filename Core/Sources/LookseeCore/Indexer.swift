import Foundation
import IOKit.ps

/// Keeps the library up to date: finds images, reads them quickly, then describes them in the background.
public actor Indexer {
    public enum Event: Sendable {
        case loaded([ImageRecord])
        case updated([ImageRecord])
        case removed([Int64])
        case progress(Progress)
    }

    public struct Progress: Sendable, Equatable {
        /// `glancing` is the pass that makes images searchable. What comes after only adds detail.
        public enum Phase: Sendable, Equatable { case idle, looking, glancing, reading, describing }
        public enum Pause: Sendable, Equatable { case savingPower, onBattery }
        public var phase: Phase = .idle
        public var pause: Pause?
        public var done = 0
        public var total = 0
        public init() {}
    }

    public nonisolated let events: AsyncStream<Event>
    private let send: AsyncStream<Event>.Continuation
    private let store: Store
    private let index: SearchIndex
    private let describer = Describer()
    private let looker: Looker?
    private let thumbnails: URL
    private var known: [String: ImageRecord] = [:]
    private var work: Task<Void, Never>?
    private var isLoaded = false

    /// Images still to do in the current pass, last one first.
    private var queue: [ImageRecord] = []
    /// Changes not saved yet.
    private var changed: [String: ImageRecord] = [:]
    /// Images the model has been given in this run.
    private var attempted: Set<Int64> = []
    private var isDescribing = false
    private var done = 0
    private var total = 0
    /// Images finished in this run of the first pass.
    private var fresh = 0
    private var isQuiet = false
    private var current = Progress()
    private var quietUntil = ContinuousClock.now

    public init(store: Store, index: SearchIndex, thumbnails: URL, looker: Looker?) {
        self.store = store
        self.looker = looker
        self.index = index
        self.thumbnails = thumbnails
        try? FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        (events, send) = AsyncStream.makeStream()
    }

    public nonisolated func thumbnail(for id: Int64) -> URL {
        thumbnails.appending(path: "\(id).heic")
    }

    /// Brings the library in line with these folders. Calling it again replaces the run in progress.
    public func update(folders: [URL], describing: Bool = true) {
        let previous = work
        previous?.cancel()
        work = Task {
            await previous?.value
            await run(folders: folders, describing: describing)
        }
    }

    public func waitUntilDone() async { await work?.value }

    private func run(folders: [URL], describing: Bool) async {
        do {
            if !isLoaded {
                let records = try await store.all()
                known = Dictionary(records.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
                await index.add(records)
                isLoaded = true
                send.yield(.loaded(records.filter { $0.stage != .unreadable }))
            }
            report(.looking)
            let found = await FolderScanner.scan(folders)
            if Task.isCancelled { return }
            try await reconcile(with: found)
            try await glanceAll()
            try await learnAll(describing: describing)
        } catch is CancellationError {
            try? await flush()
            return
        } catch {
            send.yield(.progress(Progress()))
        }
        if !Task.isCancelled { report(.idle) }
    }

    private func reconcile(with found: [ImageRecord]) async throws {
        let paths = Set(found.map(\.path))
        let gone = known.values.filter { !paths.contains($0.path) }
        if !gone.isEmpty {
            let ids = gone.map(\.id)
            try await store.delete(ids)
            await index.remove(ids)
            for record in gone {
                known[record.path] = nil
                try? FileManager.default.removeItem(at: thumbnail(for: record.id))
            }
            send.yield(.removed(ids))
        }
        let fresh = found.filter { file in
            guard let old = known[file.path] else { return true }
            return abs(old.modified.timeIntervalSince(file.modified)) > 1 || old.byteCount != file.byteCount
        }
        for record in try await store.save(fresh) { known[record.path] = record }
    }

    // MARK: Working through the images

    /// Screenshots first, since they are the hardest to find any other way, then newest first.
    private func pending(_ stage: ImageRecord.Stage) -> [ImageRecord] {
        known.values.filter { $0.stage == stage }.sorted(by: Self.comesFirst)
    }

    private static func comesFirst(_ a: ImageRecord, _ b: ImageRecord) -> Bool {
        a.isScreenshot == b.isScreenshot ? a.created > b.created : a.isScreenshot
    }

    /// Works on a few images at a time until `next` runs out.
    private nonisolated func work(
        width: Int, next: @escaping @Sendable () async throws -> ImageRecord?,
        step: @escaping @Sendable (ImageRecord) async throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<width {
                group.addTask(priority: .utility) {
                    while let record = try await next() { try await step(record) }
                }
            }
            try await group.waitForAll()
        }
    }

    /// Changes the latest version of a record, so that reading and describing the same image at once is safe.
    private func apply(to path: String, batch: Int, _ change: @Sendable (inout ImageRecord) -> Void) async throws {
        guard var record = known[path] else { return }
        change(&record)
        known[path] = record
        changed[path] = record
        if changed.count >= batch { try await flush() }
    }

    private func flush() async throws {
        guard !changed.isEmpty else { return }
        let records = Array(changed.values)
        changed = [:]
        try await store.save(records)
        await index.add(records)
        send.yield(.updated(records.filter { $0.stage != .unreadable }))
    }

    /// Stops working while the Mac is hot or saving power. Describing takes the most energy, so it also waits for a
    /// charger.
    private func rest(needsCharger: Bool = false) async throws {
        try Task.checkCancellation()
        while let pause = Self.reasonToPause(needsCharger: needsCharger) {
            current.pause = pause
            send.yield(.progress(current))
            try await Task.sleep(for: .seconds(20))
        }
        if current.pause != nil, !needsCharger || current.phase == .describing {
            current.pause = nil
            send.yield(.progress(current))
        }
    }

    private static func reasonToPause(needsCharger: Bool) -> Progress.Pause? {
        let process = ProcessInfo.processInfo
        if process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            return .savingPower
        }
        guard needsCharger, let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        else { return nil }
        return source == kIOPMBatteryPowerKey ? .onBattery : nil
    }

    private func takeFromQueue() async throws -> ImageRecord? {
        try await rest()
        return queue.popLast()
    }

    // MARK: First pass: thumbnail, a look at the picture and a quick read of its text

    private func glanceAll() async throws {
        queue = known.values.filter(needsGlance).sorted { Self.comesFirst($1, $0) }
        guard !queue.isEmpty else { return }
        total = known.values.count { $0.stage != .unreadable }
        done = total - queue.count
        fresh = 0
        // A new screenshot now and then is not worth mentioning.
        isQuiet = queue.count <= 20 && done > 0
        if !isQuiet { report(.glancing, done, total) }
        try await work(width: 6) { try await self.takeFromQueue() } step: { [looker] record in
            let thumbnail = self.thumbnail(for: record.id)
            // Added before pictures were looked at. The thumbnail is all that takes.
            if record.stage != .found, let looker, let small = ImageReader.downsample(thumbnail, to: 448),
               let look = try? await looker.look(at: small) {
                try await self.finishLook(record.path, look)
            } else {
                let glance = await ImageReader.glance(record.url, thumbnail: thumbnail, looker: looker)
                try await self.finishGlance(record.path, glance)
            }
        }
        try await flush()
    }

    private func needsGlance(_ record: ImageRecord) -> Bool {
        record.stage == .found || looker != nil && record.look.isEmpty && record.stage != .unreadable
    }

    /// The first few go out one by one so there is something to see right away.
    private var glanceBatch: Int { fresh <= 24 ? 1 : 48 }

    private func countGlance() {
        done += 1
        fresh += 1
        if !isQuiet { report(.glancing, done, total) }
    }

    private func finishLook(_ path: String, _ look: Data) async throws {
        countGlance()
        try await apply(to: path, batch: glanceBatch) { $0.look = look }
    }

    private func finishGlance(_ path: String, _ glance: ImageReader.Glance?) async throws {
        countGlance()
        try await apply(to: path, batch: glanceBatch) { record in
            guard let glance else {
                record.stage = .unreadable
                return
            }
            record.width = glance.width
            record.height = glance.height
            record.tags = glance.tags
            record.look = glance.look
            // Text that was read carefully is better than this quick look at it.
            if record.stage == .found {
                record.lines = glance.lines
                record.stage = .seen
            }
        }
    }

    // MARK: Second pass: a careful read and a description, side by side

    /// The two don't wait for each other. The careful text reader can take minutes to warm up after a restart,
    /// and descriptions are what make an image findable by what it shows.
    private func learnAll(describing: Bool) async throws {
        let describes = describing && describer.status == .ready
        attempted = []
        isDescribing = describes
        done = known.values.count { describes ? $0.stage == .described : $0.stage >= .read && $0.stage != .unreadable }
        total = known.values.count { $0.stage != .unreadable }
        guard done < total else { return }
        report(describes ? .describing : .reading, done, total)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await self.readAll() }
            if describes { group.addTask { try await self.describeAll() } }
            try await group.waitForAll()
        }
        try await flush()
    }

    private func readAll() async throws {
        // A second round picks up anything that failed while the text model was warming up.
        for _ in 0..<2 {
            queue = pending(.seen).reversed()
            try await work(width: 2) { try await self.takeFromQueue() } step: { record in
                guard let lines = try? await ImageReader.readText(record.url) else { return }
                try await self.finishReading(record.path, lines)
            }
        }
    }

    private func finishReading(_ path: String, _ lines: [TextLine]) async throws {
        try await apply(to: path, batch: isDescribing ? 1 : 12) { record in
            record.lines = lines
            record.stage = record.summary.isEmpty ? .read : .described
        }
        if !isDescribing {
            done += 1
            report(.reading, done, total)
        }
    }

    private func describeAll() async throws {
        try await work(width: 3) { try await self.nextToDescribe() } step: { [describer] record in
            do {
                let notes = try await describer.describe(record.url, text: record.text, isScreenshot: record.isScreenshot)
                try await self.finishDescribing(record.path, notes)
            } catch Describer.Failure.later {
                try await Task.sleep(for: .seconds(5))
                await self.retry(record.id)
            } catch Describer.Failure.declined {
                // Still findable by its text and tags.
                try await self.finishDescribing(record.path, nil)
            }
        }
    }

    private func nextToDescribe() async throws -> ImageRecord? {
        try await rest(needsCharger: true)
        // A search needs the same model, and the person typing it comes first.
        while quietUntil > .now { try await Task.sleep(for: .milliseconds(250)) }
        guard describer.status == .ready else { return nil }
        let waiting = known.values.lazy.filter { [attempted] in
            ($0.stage == .seen || $0.stage == .read) && $0.summary.isEmpty && !attempted.contains($0.id)
        }
        guard let record = waiting.min(by: Self.comesFirst) else { return nil }
        attempted.insert(record.id)
        return record
    }

    private func retry(_ id: Int64) { attempted.remove(id) }

    private func finishDescribing(_ path: String, _ notes: Describer.Notes?) async throws {
        try await apply(to: path, batch: 1) { record in
            if let notes {
                record.summary = notes.summary
                record.keywords = notes.keywords
            }
            if record.stage == .read { record.stage = .described }
        }
        done += 1
        report(.describing, done, total)
    }

    /// Leaves the on-device model free for a search.
    public func makeRoomForSearch() { quietUntil = .now + .seconds(4) }

    private func report(_ phase: Progress.Phase, _ done: Int = 0, _ total: Int = 0) {
        var progress = Progress()
        progress.phase = phase
        progress.done = done
        progress.total = total
        progress.pause = current.pause
        current = progress
        send.yield(.progress(progress))
    }
}
