import CoreGraphics

/// Packs images into full-width rows, keeping every image's own proportions.
nonisolated struct WallLayout: Equatable {
    private(set) var frames: [CGRect] = []
    private(set) var height: CGFloat = 0

    init() {}

    init(ratios: [CGFloat], width: CGFloat, rowHeight: CGFloat, spacing: CGFloat) {
        guard width > 0 else { return }
        frames.reserveCapacity(ratios.count)
        var y: CGFloat = 0
        var row: [CGFloat] = []
        var rowRatio: CGFloat = 0

        func close(isLast: Bool) {
            guard !row.isEmpty else { return }
            let available = width - spacing * CGFloat(row.count - 1)
            let full = available / rowRatio
            // The last row keeps its natural size instead of blowing up to fill the width.
            let height = isLast ? min(full, rowHeight) : full
            var x: CGFloat = 0
            for ratio in row {
                frames.append(CGRect(x: x, y: y, width: ratio * height, height: height))
                x += ratio * height + spacing
            }
            y += height + spacing
            row = []
            rowRatio = 0
        }

        for ratio in ratios {
            let ratio = min(max(ratio, 0.4), 8)
            row.append(ratio)
            rowRatio += ratio
            if rowRatio * rowHeight + spacing * CGFloat(row.count - 1) >= width { close(isLast: false) }
        }
        close(isLast: true)
        height = max(0, y - spacing)
    }

    /// The images that touch a vertical band. Rows are in order, so two binary searches are enough.
    func visible(in band: ClosedRange<CGFloat>) -> Range<Int> {
        func first(where test: (CGRect) -> Bool) -> Int {
            var low = 0, high = frames.count
            while low < high {
                let middle = (low + high) / 2
                if test(frames[middle]) { high = middle } else { low = middle + 1 }
            }
            return low
        }
        let start = first { $0.maxY >= band.lowerBound }
        let end = first { $0.minY > band.upperBound }
        return start..<max(start, end)
    }

    /// The image nearest above or below another, for arrow keys. `rows` is 1 or -1.
    func neighbor(of index: Int, rows: Int) -> Int? {
        guard frames.indices.contains(index) else { return nil }
        let frame = frames[index]
        var edge = index
        while frames.indices.contains(edge), frames[edge].minY == frame.minY { edge += rows }
        guard frames.indices.contains(edge) else { return nil }
        let y = frames[edge].minY
        var row: [Int] = []
        while frames.indices.contains(edge), frames[edge].minY == y {
            row.append(edge)
            edge += rows
        }
        return row.min { abs(frames[$0].midX - frame.midX) < abs(frames[$1].midX - frame.midX) }
    }
}
