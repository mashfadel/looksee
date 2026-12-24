import LookseeCore
import SwiftUI

/// The images, packed into rows. Only the ones on screen exist as views, and they keep their identity when results
/// change, so they glide to their new places.
struct WallView: View {
    let layout: WallLayout
    let size: CGSize
    let padding: CGFloat
    @Environment(AppModel.self) private var model
    @State private var top: CGFloat = 0
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(visible, id: \.id) { item in
                    TileView(record: item.record, size: item.frame.size, isSelected: model.selection == item.id)
                        .offset(x: item.frame.minX, y: item.frame.minY)
                        .transition(.opacity.combined(with: .scale(0.92)))
                }
            }
            .frame(width: size.width - padding * 2, height: layout.height, alignment: .topLeading)
            .padding(.horizontal, padding)
            .padding(.bottom, padding)
        }
        .scrollPosition($position)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) {
            // Steps of 200 points, so scrolling doesn't rebuild the wall on every frame.
            ($0.contentOffset.y / 200).rounded(.down) * 200
        } action: { top = $1 }
        .onChange(of: model.query) { position.scrollTo(edge: .top) }
        .onChange(of: model.selection) { reveal() }
    }

    private struct Item {
        let id: Int64
        let record: ImageRecord
        let frame: CGRect
    }

    private var visible: [Item] {
        layout.visible(in: (top - 300)...(top + size.height + 500)).compactMap { index in
            guard model.shown.indices.contains(index), let record = model.records[model.shown[index]] else { return nil }
            return Item(id: record.id, record: record, frame: layout.frames[index])
        }
    }

    private func reveal() {
        guard model.hasMoved, let id = model.selection, let index = model.shown.firstIndex(of: id),
              layout.frames.indices.contains(index) else { return }
        let target = min(max(0, layout.frames[index].midY - size.height / 2), max(0, layout.height + padding - size.height))
        withAnimation(.smooth(duration: 0.25)) { position.scrollTo(y: target) }
    }
}

private struct TileView: View {
    let record: ImageRecord
    let size: CGSize
    let isSelected: Bool
    @Environment(AppModel.self) private var model
    @State private var image: NSImage?
    @State private var isHovered = false

    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                // Tiles have the shape of their image, except for extremely long ones, which are shown whole with room around.
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(record.aspectRatio, contentMode: .fit)
                    .overlay { MarkedLines(lines: SearchIndex.matchingLines(in: record, for: model.query)) }
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(isHovered ? 0.35 : 0.1), lineWidth: isHovered ? 1.5 : 0.5) }
        .overlay { if isSelected { shape.strokeBorder(Color.marker, lineWidth: 3.5) } }
        .contentShape(shape)
        .onHover { isOver in
            isHovered = isOver
            if isOver { model.touch() }
        }
        .onTapGesture {
            model.select(record.id)
            model.enlarge(true)
        }
        .onDrag { NSItemProvider(contentsOf: record.url) ?? NSItemProvider() }
        .contextMenu { ImageMenu(record: record) }
        .accessibilityElement()
        .accessibilityLabel(record.summary.isEmpty ? record.fileName : record.summary)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            model.select(record.id)
            model.enlarge(true)
        }
        .task(id: record.modified) {
            if let cached = model.thumbnails.cached(record.id) {
                image = cached
            } else if let loaded = await model.thumbnails.load(record) {
                withAnimation(.easeOut(duration: 0.15)) { image = loaded }
            }
        }
    }
}

/// The selected image, as large as the glass allows. Click it to go back to the others.
struct LargeView: View {
    let record: ImageRecord
    @Environment(AppModel.self) private var model
    @State private var full: (id: Int64, image: NSImage)?

    var body: some View {
        ZStack {
            Color.clear
            if let image = full?.id == record.id ? full?.image : model.thumbnails.cached(record.id) {
                Image(nsImage: image)
                    .resizable()
                    .overlay { MarkedLines(lines: SearchIndex.matchingLines(in: record, for: model.query)).id(record.id) }
                    .aspectRatio(record.aspectRatio, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .onDrag { NSItemProvider(contentsOf: record.url) ?? NSItemProvider() }
                    .contextMenu { ImageMenu(record: record) }
            }
        }
        .contentShape(.rect)
        .onTapGesture { model.enlarge(false) }
        .task(id: record.id) {
            guard let image = await Thumbnails.full(record.url), !Task.isCancelled else { return }
            full = (record.id, image)
        }
        .accessibilityElement()
        .accessibilityLabel(record.summary.isEmpty ? record.fileName : record.summary)
    }
}

private struct ImageMenu: View {
    let record: ImageRecord
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Copy Image", systemImage: "doc.on.doc") { model.copyImage(record) }
        Button("Copy Text in Image", systemImage: "text.viewfinder") { model.copyText(record) }.disabled(record.lines.isEmpty)
        Divider()
        Button("Open", systemImage: "arrow.up.forward.app") { Actions.open(record) }
        Button("Show in Finder", systemImage: "folder") { Actions.reveal(record) }
    }
}

/// Highlighter strokes over the words that matched, drawn from left to right.
private struct MarkedLines: View {
    let lines: [TextLine]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDrawn = false

    var body: some View {
        GeometryReader { proxy in
            ForEach(Array(lines.enumerated()), id: \.element) { index, line in
                let box = CGRect(
                    x: line.box.minX * proxy.size.width, y: line.box.minY * proxy.size.height,
                    width: line.box.width * proxy.size.width, height: line.box.height * proxy.size.height
                ).insetBy(dx: -3, dy: -1.5)
                RoundedRectangle(cornerRadius: min(5, box.height / 3), style: .continuous)
                    .fill(Color.marker.opacity(0.4))
                    .frame(width: box.width, height: box.height)
                    .scaleEffect(x: isDrawn || reduceMotion ? 1 : 0, anchor: .leading)
                    .offset(x: box.minX, y: box.minY)
                    .animation(.easeOut(duration: 0.3).delay(0.2 + Double(index) * 0.05), value: isDrawn)
            }
        }
        .allowsHitTesting(false)
        .onAppear { isDrawn = true }
    }
}
