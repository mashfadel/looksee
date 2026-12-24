import LookseeCore
import SwiftUI

/// One line under the search field that always answers "did it look through everything?".
struct StatusView: View {
    static let height: CGFloat = 32

    let openSettings: () -> Void
    @Environment(AppModel.self) private var model

    /// Nothing to say when every image can be searched and nobody is searching.
    static func isNeeded(_ model: AppModel) -> Bool { model.isSearching || !model.hasSeenEverything }

    var body: some View {
        HStack(spacing: 8) {
            if !model.hasSeenEverything { ring }
            Text(sentence)
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.7))
                .contentTransition(.opacity)
                .animation(.smooth(duration: 0.2), value: sentence)
            Spacer(minLength: 12)
            if model.hasSeenEverything, let detail {
                Button(action: openSettings) { Text(detail).monospacedDigit() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary.opacity(0.5))
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
        .frame(height: Self.height)
        .accessibilityElement(children: .combine)
    }

    private var ring: some View {
        let progress = model.progress
        return ZStack {
            Circle().stroke(.primary.opacity(0.15), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress.total > 0 ? max(0.02, Double(progress.done) / Double(progress.total)) : 0.02)
                .stroke(Color.marker, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: progress.done)
        }
        .frame(width: 13, height: 13)
    }

    private var sentence: String {
        let progress = model.progress, matches = model.shown.count
        guard model.hasSeenEverything else {
            guard progress.phase == .glancing, progress.total > 0 else { return "Finding the images on your Mac" }
            let count = "\(progress.done.formatted()) of \(progress.total.formatted()) images"
            let rest = progress.pause != nil ? "Paused to save power" : model.timeLeft.map { "\($0.roughly) left" }
            let ending = rest.map { ". \($0)" } ?? ""
            guard model.isSearching else { return "\(count) ready to search\(ending)" }
            let found = matches == 0 ? "No match yet" : matches == 1 ? "1 match so far" : "\(matches.formatted()) matches so far"
            return "\(found). Searched \(count)\(ending)"
        }
        let total = model.records.count
        let all = total == 1 ? "your 1 image" : "all \(total.formatted()) images"
        if matches == 0 { return model.isAnswering ? "Searching \(all)" : "No match. Searched \(all), so try other words" }
        return "\(matches == 1 ? "1 match" : "\(matches.formatted()) matches"). Searched \(all)"
    }

    /// Descriptions take hours for a large library and only refine what can already be found.
    private var detail: String? {
        let progress = model.progress
        guard progress.phase == .describing || progress.phase == .reading, progress.total > 0 else { return nil }
        if progress.pause != nil { return "Adding detail, paused" }
        return "Adding detail, \((Double(progress.done) / Double(progress.total)).formatted(.percent.precision(.fractionLength(0))))"
    }
}

extension Duration {
    /// "About 6 minutes", rounded so it doesn't flicker.
    var roughly: String {
        let minutes = Double(components.seconds) / 60
        if minutes < 1 { return "Less than a minute" }
        if minutes < 90 { return minutes < 1.5 ? "About a minute" : "About \(Int(minutes.rounded())) minutes" }
        return "About \(Int((minutes / 60).rounded())) hours"
    }
}
