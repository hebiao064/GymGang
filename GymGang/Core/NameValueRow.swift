import SwiftUI

extension String {
    /// 「60 kg」换行时不拆成两行
    var unbroken: String { replacingOccurrences(of: " ", with: "\u{A0}") }
}

/// 左边是名字和说明，右边是重量一类的数。数永远整个显示：名字两行还放不下时，数换到名字下面。
/// 依次放三个：名字、说明、数。三个都不要限制在一行里，也不要自己撑满宽度。
struct NameValueRow: Layout {
    /// 字很大时直接一行一个
    var isStacked = false
    var spacing: CGFloat = 12
    /// 名字和说明之间
    var gap: CGFloat = 4

    private struct Plan { var size: CGSize, frames: [CGRect] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        guard width.isFinite else {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            return CGSize(width: max(sizes[0].width, sizes[1].width) + spacing + sizes[2].width, height: max(sizes[0].height + gap + sizes[1].height, sizes[2].height))
        }
        return plan(width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, plan(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func plan(_ width: CGFloat, _ subviews: Subviews) -> Plan {
        let name = subviews[0], detail = subviews[1], value = subviews[2]
        func fit(_ view: LayoutSubview, _ width: CGFloat) -> CGSize {
            let ideal = view.sizeThatFits(.unspecified)
            return ideal.width <= width ? ideal : view.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
        let whole = name.sizeThatFits(.unspecified), number = value.sizeThatFits(.unspecified), room = width - spacing - number.width
        // 名字一行放得下，或者还够宽、两行放得下，才和数并排。太窄时长单词会从中间断开
        let isBeside = !isStacked && (whole.width <= room || room >= whole.height * 6 && fit(name, room).height <= whole.height * 2.4)
        guard isBeside else {
            var y: CGFloat = 0
            var frames = [CGRect](repeating: .zero, count: 3)
            for (i, view) in [(0, name), (2, value), (1, detail)] {
                let size = fit(view, width)
                if y > 0, size.height > 0 { y += gap }
                frames[i] = CGRect(origin: CGPoint(x: 0, y: y), size: size)
                y += size.height
            }
            return Plan(size: CGSize(width: width, height: y), frames: frames)
        }
        let title = fit(name, room), note = detail.sizeThatFits(.unspecified), space = note.height > 0 ? gap : 0
        // 说明比名字那一列宽就用整行，数只和名字对齐
        if note.width > room {
            let note = fit(detail, width), top = max(title.height, number.height)
            return Plan(size: CGSize(width: width, height: top + space + note.height), frames: [
                CGRect(origin: CGPoint(x: 0, y: (top - title.height) / 2), size: title),
                CGRect(origin: CGPoint(x: 0, y: top + space), size: note),
                CGRect(origin: CGPoint(x: width - number.width, y: (top - number.height) / 2), size: number)
            ])
        }
        let left = title.height + space + note.height, height = max(left, number.height), top = (height - left) / 2
        return Plan(size: CGSize(width: width, height: height), frames: [
            CGRect(origin: CGPoint(x: 0, y: top), size: title),
            CGRect(origin: CGPoint(x: 0, y: top + title.height + space), size: note),
            CGRect(origin: CGPoint(x: width - number.width, y: (height - number.height) / 2), size: number)
        ])
    }
}

/// 几个数并排，左右撑满。一行放不下就第一个单独一行，其余的在下面；再放不下一行一个。不靠缩小或截断去挤
struct NumberRow: Layout {
    /// 并排时至少隔多远
    var spacing: CGFloat = 14
    var lineSpacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        let ideal = rows.map { $0.reduce(CGFloat(0)) { $0 + $1.size.width } + spacing * CGFloat($0.count - 1) }.max() ?? 0
        return CGSize(width: proposal.width ?? ideal, height: rows.reduce(CGFloat(0)) { $0 + height($1) } + lineSpacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(bounds.width, subviews)
        var y = bounds.minY
        for row in rows {
            let free = bounds.width - row.reduce(0) { $0 + $1.size.width }
            // 换了行的靠左排，不撑开
            let gap = rows.count > 1 ? min(spacing * 2, row.count > 1 ? free / CGFloat(row.count - 1) : 0) : row.count > 1 ? free / CGFloat(row.count - 1) : 0
            var x = bounds.minX
            for item in row {
                item.view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + gap
            }
            y += height(row) + lineSpacing
        }
    }

    private typealias Item = (view: LayoutSubview, size: CGSize)
    private func height(_ row: [Item]) -> CGFloat { row.map(\.size.height).max() ?? 0 }
    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[Item]] {
        let items: [Item] = subviews.map { view in
            let ideal = view.sizeThatFits(.unspecified)
            return (view, ideal.width <= width ? ideal : view.sizeThatFits(ProposedViewSize(width: width, height: nil)))
        }
        func fits(_ row: [Item]) -> Bool { row.reduce(CGFloat(0)) { $0 + $1.size.width } + spacing * CGFloat(row.count - 1) <= width }
        guard items.count > 1, !fits(items) else { return [items] }
        let rest = Array(items.dropFirst())
        return fits(rest) ? [[items[0]], rest] : items.map { [$0] }
    }
}
