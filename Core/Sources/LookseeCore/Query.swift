import Foundation

/// What the person typed, split into words to match and an optional time range.
public struct Query: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case any, screenshots, photos }

    public var words: [String]
    /// Everything that was typed apart from the date, for matching against pictures.
    public var phrase: String
    public var dates: Range<Date>?
    /// The part of the query that was read as a date, for showing back to the person.
    public var dateLabel: String?
    public var prefersScreenshots = false

    public init(_ text: String, now: Date = .now, calendar: Calendar = .current) {
        var tokens = Words.split(text)
        if let match = Self.dateRange(in: tokens, now: now, calendar: calendar) {
            dates = match.range
            dateLabel = tokens[match.tokens].joined(separator: " ")
            tokens.removeSubrange(match.tokens)
        }
        if let index = tokens.firstIndex(where: { ["screenshot", "screenshots", "screengrab"].contains($0) }), tokens.count > 1 || dates != nil {
            tokens.remove(at: index)
            prefersScreenshots = true
        }
        phrase = tokens.joined(separator: " ")
        let meaningful = tokens.filter { !Words.ignored.contains($0) }
        // "a" on its own is the start of a sentence, not a search.
        words = meaningful.filter { $0.count > 1 || !$0.utf8.allSatisfy { $0 < 128 } || tokens.count > 1 }
    }

    public var isEmpty: Bool { words.isEmpty && dates == nil }

    private static let months = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december",
    ]

    private static func dateRange(
        in tokens: [String], now: Date, calendar: Calendar
    ) -> (tokens: Range<Int>, range: Range<Date>)? {
        func unit(_ component: Calendar.Component, offset: Int) -> Range<Date>? {
            guard let date = calendar.date(byAdding: component, value: offset, to: now),
                  let interval = calendar.dateInterval(of: component, for: date) else { return nil }
            return interval.start..<interval.end
        }
        let units: [String: Calendar.Component] = ["week": .weekOfYear, "month": .month, "year": .year]

        for (index, token) in tokens.enumerated() {
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            let start = index > 0 && ["in", "from", "since", "during", "on"].contains(tokens[index - 1]) ? index - 1 : index

            if token == "today", let range = unit(.day, offset: 0) { return (start..<index + 1, range) }
            if token == "yesterday", let range = unit(.day, offset: -1) { return (start..<index + 1, range) }
            if token == "last" || token == "this", let next, let component = units[next],
               let range = unit(component, offset: token == "last" ? -1 : 0) {
                return (start..<index + 2, range)
            }
            if let month = months.firstIndex(of: token) {
                let year = next.flatMap(Int.init).flatMap { (1990...2100).contains($0) ? $0 : nil }
                // "march" and "may" are ordinary words, so ask for a hint: "in march" or "march 2026".
                guard year != nil || start < index else { continue }
                let current = calendar.dateComponents([.year, .month], from: now)
                let guess = month + 1 > current.month! ? current.year! - 1 : current.year!
                guard let date = calendar.date(from: DateComponents(year: year ?? guess, month: month + 1)),
                      let interval = calendar.dateInterval(of: .month, for: date) else { continue }
                return (start..<index + (year == nil ? 1 : 2), interval.start..<interval.end)
            }
            if start < index, let year = Int(token), (1990...2100).contains(year),
               let date = calendar.date(from: DateComponents(year: year)),
               let interval = calendar.dateInterval(of: .year, for: date) {
                return (start..<index + 1, interval.start..<interval.end)
            }
        }
        return nil
    }
}
