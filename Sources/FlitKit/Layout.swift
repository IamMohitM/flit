import CoreGraphics

/// Pure geometry: where every tile goes. Origin is top-left.
public struct SwitcherLayout: Equatable {
    public var tiles: [CGRect] = []
    /// Full content height, which can exceed the visible height when scrolling.
    public var contentHeight: CGFloat = 0
    /// Size of the whole panel.
    public var panel: CGSize = .zero
    public var thumbHeight: CGFloat = 0
    public var iconSize: CGFloat = 0
    public var header: CGFloat = 0
    public var footer: CGFloat = 0

    public static let tilePadding: CGFloat = 8
    public static let edge: CGFloat = 16

    public static func compute(style: LayoutStyle, aspects: [CGFloat], appearance a: Appearance,
                               bounds: CGSize, searching: Bool) -> SwitcherLayout {
        let header: CGFloat = searching ? 44 : 0
        let limit = CGSize(width: bounds.width * a.maxWidth - edge * 2, height: bounds.height * a.maxHeight - edge * 2 - header)
        var out: SwitcherLayout
        switch style {
        case .thumbnails: out = thumbnails(aspects, a, limit)
        case .icons: out = icons(aspects.count, a, limit)
        case .list: out = list(aspects.count, a, limit)
        }
        out.header = header
        let minWidth: CGFloat = searching || aspects.isEmpty ? min(320, limit.width) : 0
        let grow = max(0, minWidth - out.panel.width)
        if grow > 0 { out.tiles = out.tiles.map { $0.offsetBy(dx: (grow / 2).rounded(), dy: 0) } }
        let body = min(out.contentHeight, limit.height - out.footer)
        out.panel = CGSize(width: out.panel.width + grow + edge * 2, height: body + out.footer + header + edge * 2)
        return out
    }

    // MARK: Styles

    private static func thumbnails(_ aspects: [CGFloat], _ a: Appearance, _ limit: CGSize) -> SwitcherLayout {
        let title: CGFloat = a.titles == .none && !a.showAppIcon ? 0 : max(CGFloat(a.fontSize) + 6, 20) + 6
        let gap = CGFloat(a.spacing)
        var height = CGFloat(a.thumbnailHeight)
        var rows: [Range<Int>] = [], widths: [CGFloat] = []
        // Shrink previews until everything fits, so scrolling is a last resort.
        while true {
            widths = aspects.map { (min(max(height * $0, height * 0.72), height * 2.1, limit.width - tilePadding * 2) + tilePadding * 2).rounded() }
            rows = wrap(widths, gap, limit.width)
            let total = CGFloat(rows.count) * (height + tilePadding * 2 + title + gap) - gap
            if total <= limit.height || height <= 72 { break }
            height = max(72, (height * 0.94).rounded(.down))
        }
        var out = place(balance(widths, gap, limit.width, rows), widths, gap, height + tilePadding * 2 + title)
        out.thumbHeight = height
        return out
    }

    private static func icons(_ count: Int, _ a: Appearance, _ limit: CGSize) -> SwitcherLayout {
        let gap = min(CGFloat(a.spacing), 12)
        let footer: CGFloat = a.titles == .none ? 0 : CGFloat(a.fontSize) + 18
        var icon = CGFloat(a.iconSize)
        var rows: [Range<Int>] = [], widths: [CGFloat] = []
        while true {
            widths = Array(repeating: icon + tilePadding * 2, count: count)
            rows = wrap(widths, gap, limit.width)
            let total = CGFloat(rows.count) * (icon + tilePadding * 2 + gap) - gap + footer
            if (total <= limit.height && rows.count <= 2) || icon <= 44 { break }
            icon = max(44, (icon * 0.94).rounded(.down))
        }
        var out = place(balance(widths, gap, limit.width, rows), widths, gap, icon + tilePadding * 2)
        out.iconSize = icon
        out.footer = footer
        // Leave room for the selected title.
        let grow = footer > 0 ? max(0, min(300, limit.width) - out.panel.width) : 0
        out.panel.width += grow
        out.tiles = out.tiles.map { $0.offsetBy(dx: (grow / 2).rounded(), dy: 0) }
        return out
    }

    private static func list(_ count: Int, _ a: Appearance, _ limit: CGSize) -> SwitcherLayout {
        var out = SwitcherLayout()
        let width = min(CGFloat(a.listWidth), limit.width), height = CGFloat(a.rowHeight), gap: CGFloat = 2
        out.tiles = (0..<count).map { CGRect(x: 0, y: CGFloat($0) * (height + gap), width: width, height: height) }
        out.contentHeight = max(0, CGFloat(count) * (height + gap) - gap)
        out.panel = CGSize(width: width, height: 0)
        out.iconSize = (height * 0.62).rounded()
        return out
    }

    // MARK: Rows

    private static func wrap(_ widths: [CGFloat], _ gap: CGFloat, _ limit: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = [], start = 0, x: CGFloat = 0
        for (i, w) in widths.enumerated() {
            if i > start, x + w > limit { rows.append(start..<i); start = i; x = 0 }
            x += w + gap
        }
        if start < widths.count { rows.append(start..<widths.count) }
        return rows
    }

    /// Finds the narrowest width with the same number of rows, so the last row is never a lone leftover.
    private static func balance(_ widths: [CGFloat], _ gap: CGFloat, _ limit: CGFloat, _ rows: [Range<Int>]) -> [Range<Int>] {
        guard rows.count > 1 else { return rows }
        var low = widths.max() ?? 0, high = limit, best = rows
        while high - low > 4 {
            let mid = (low + high) / 2, candidate = wrap(widths, gap, mid)
            if candidate.count == rows.count { best = candidate; high = mid } else { low = mid }
        }
        return best
    }

    private static func place(_ rows: [Range<Int>], _ widths: [CGFloat], _ gap: CGFloat, _ height: CGFloat) -> SwitcherLayout {
        var out = SwitcherLayout()
        let rowWidths = rows.map { row in widths[row].reduce(0, +) + gap * CGFloat(row.count - 1) }
        let full = rowWidths.max() ?? 0
        for (r, row) in rows.enumerated() {
            var x = ((full - rowWidths[r]) / 2).rounded()
            for i in row {
                out.tiles.append(CGRect(x: x, y: CGFloat(r) * (height + gap), width: widths[i], height: height))
                x += widths[i] + gap
            }
        }
        out.contentHeight = max(0, CGFloat(rows.count) * (height + gap) - gap)
        out.panel = CGSize(width: full, height: 0)
        return out
    }

    // MARK: Navigation

    public enum Direction { case left, right, up, down }

    public func neighbor(of index: Int, _ direction: Direction, wrap: Bool) -> Int {
        guard tiles.indices.contains(index) else { return 0 }
        let step: (Int) -> Int = { next in
            if tiles.indices.contains(next) { return next }
            return wrap ? (next + tiles.count) % tiles.count : index
        }
        switch direction {
        case .left: return step(index - 1)
        case .right: return step(index + 1)
        case .up, .down:
            let from = tiles[index]
            let ys = Set(tiles.map(\.minY)).sorted()
            guard let row = ys.firstIndex(of: from.minY) else { return index }
            var target = row + (direction == .down ? 1 : -1)
            if !ys.indices.contains(target) {
                guard wrap else { return index }
                target = (target + ys.count) % ys.count
            }
            return tiles.indices.filter { tiles[$0].minY == ys[target] }
                .min { abs(tiles[$0].midX - from.midX) < abs(tiles[$1].midX - from.midX) } ?? index
        }
    }
}
