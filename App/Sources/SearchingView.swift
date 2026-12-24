import LookseeCore
import SwiftUI

/// Shown while there is nothing to show yet: a strip of your own images with a light hopping between them, like the
/// logo looking for the right tile. It keeps the same size whether the search is running or came up empty, so the
/// glass doesn't jump.
struct SearchingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ids: [Int64] = []
    @State private var lit: Int64?

    private enum Mood { case searching, waiting, empty }

    private var mood: Mood {
        if model.isAnswering { return .searching }
        return model.hasSeenEverything ? .empty : .waiting
    }

    private static let rowHeight: CGFloat = 72
    private static let spacing: CGFloat = 8
    private static let padding: CGFloat = 14

    var body: some View {
        strip
        .padding(.horizontal, Self.padding)
        .padding(.top, 2)
        .padding(.bottom, Self.padding)
        .frame(width: ComposerView.width, alignment: .leading)
        .onAppear { ids = pick() }
        // On the first run a search can start before there are any images. Blank tiles hold their place.
        .onChange(of: model.records.count) {
            if ids.first ?? -1 < 0, model.records.count >= 40 { withAnimation(.smooth) { ids = pick() } }
        }
        .task(id: mood) { await hop() }
    }

    private var strip: some View {
        let layout = layout
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(ids, layout.frames)), id: \.0) { id, frame in
                Tile(id: id, isLit: lit == id, isDim: mood == .empty)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: ComposerView.width - Self.padding * 2, height: layout.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var layout: WallLayout { Self.layout(for: ids, in: model) }

    private static func layout(for ids: [Int64], in model: AppModel) -> WallLayout {
        WallLayout(
            ratios: ids.map { model.records[$0]?.aspectRatio ?? [1.5, 0.7, 1.8, 1.1, 0.8][Int(-$0) % 5] },
            width: ComposerView.width - padding * 2, rowHeight: rowHeight, spacing: spacing
        )
    }

    /// Enough random images to fill exactly two rows, or blank tiles, which have negative numbers.
    private func pick() -> [Int64] {
        let sample = model.sample(40)
        let pool = sample.count < 40 ? (1...40).map { -Int64($0) } : sample
        let frames = Self.layout(for: pool, in: model).frames
        let rows = Set(frames.map(\.minY)).sorted()
        // The last row may not reach the edge, so it only counts when there is nothing else.
        let full = rows.dropLast().prefix(2)
        guard let last = full.last else { return [] }
        return Array(pool.prefix(frames.count { $0.minY <= last }))
    }

    private func hop() async {
        guard mood != .empty else {
            withAnimation(.smooth(duration: 0.5)) { lit = nil }
            return
        }
        let pause: Duration = reduceMotion ? .seconds(1.5) : mood == .searching ? .milliseconds(170) : .milliseconds(1100)
        while !Task.isCancelled {
            let next = ids.filter { $0 != lit }.randomElement()
            withAnimation(.smooth(duration: mood == .searching ? 0.22 : 0.6)) { lit = next }
            do { try await Task.sleep(for: pause) } catch { return }
        }
    }

    private struct Tile: View {
        let id: Int64
        let isLit: Bool
        let isDim: Bool
        @Environment(AppModel.self) private var model
        @State private var image: NSImage?

        private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        var body: some View {
            Color.clear
                .overlay {
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity)
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .clipShape(shape)
                .saturation(isLit ? 1 : 0)
                .opacity(isLit ? 1 : isDim ? 0.22 : 0.38)
                .overlay { shape.strokeBorder(Color.marker, lineWidth: 3).opacity(isLit ? 1 : 0) }
                .shadow(color: .marker.opacity(isLit ? 0.55 : 0), radius: 12)
                .zIndex(isLit ? 1 : 0)
                .task(id: id) {
                    guard id > 0 else { return }
                    image = model.thumbnails.cached(id)
                    if image == nil, let loaded = await model.thumbnails.load(id) {
                        withAnimation(.easeOut(duration: 0.15)) { image = loaded }
                    }
                }
        }
    }
}
