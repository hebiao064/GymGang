import SwiftUI
import UIKit

/// 一列卡片按住就能拖着换顺序：按住的跟着手指走，旁边的提前让位，拖到上下边缘会自己滚。
///
/// 拖的时候每张卡片都收成一行，方便看清顺序。收起来空出的地方留在上下两头，整页高度不变，手指底下的那张就不会跑开。
/// 真正的顺序松手才改，途中只挪画面
@MainActor
@Observable
final class RowMover {
    /// 按住的是哪一张
    private(set) var lifted: AnyHashable?
    /// 它跟着手指走了多远。只有它自己读，别的卡片不用跟着重画
    private(set) var shift: CGFloat = 0
    private(set) var from = 0
    /// 现在松手会排第几
    private(set) var to = 0
    private(set) var gapAbove: CGFloat = 0
    private(set) var gapBelow: CGFloat = 0

    /// 从上到下都有谁，各多高：整张的，和收成一行以后的
    @ObservationIgnored var ids: [AnyHashable] = []
    @ObservationIgnored var full: [AnyHashable: CGFloat] = [:]
    @ObservationIgnored var short: [AnyHashable: CGFloat] = [:]
    @ObservationIgnored weak var scroll: UIScrollView?
    @ObservationIgnored let spacing: CGFloat
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var finger = CGPoint.zero
    @ObservationIgnored private var start: CGFloat = 0
    /// 收成一行后，整列的上沿和下沿在滚动内容里的位置
    @ObservationIgnored private var bounds: ClosedRange<CGFloat> = 0...0

    init(spacing: CGFloat) { self.spacing = spacing }

    /// 手指按在卡片的 local 处（从卡片上沿算）。false 表示现在拖不了
    func lift(_ id: AnyHashable, at local: CGFloat, finger: CGPoint) -> Bool {
        guard lifted == nil, let i = ids.firstIndex(of: id), ids.count > 1, let scroll, ids.allSatisfy({ full[$0] != nil && short[$0] != nil }) else { return false }
        let short = ids.map { self.short[$0]! }, spare = zip(ids, short).map { max(0, full[$0]! - $1) }
        // 按在展开的部分上：收起来以后整列往下挪，让这一行还在手指底下
        let down = local > short[i] ? min(spare[i], local - short[i] / 2) : 0
        let y = scroll.convert(finger, from: nil).y, top = y - local + down
        (from, to, shift, self.finger, start) = (i, i, 0, finger, y)
        gapAbove = spare[..<i].reduce(0, +) + down
        gapBelow = spare.reduce(0, +) - gapAbove
        let above = short[..<i].reduce(0) { $0 + $1 + spacing }, below = short[i...].reduce(0) { $0 + $1 + spacing } - spacing
        bounds = (top - above)...(top + below)
        lifted = id
        let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        return true
    }

    func drag(to finger: CGPoint) { if lifted != nil { self.finger = finger } }

    /// 松手。返回从第几个挪到第几个；没挪动，或者被打断了，两个数一样
    func drop(cancelled: Bool = false) -> (from: Int, to: Int) {
        guard lifted != nil else { return (0, 0) }
        let result = (from: from, to: cancelled ? from : to)
        keepInPlace(result)
        link?.invalidate()
        (link, lifted, shift, gapAbove, gapBelow, to) = (nil, nil, 0, 0, 0, from)
        return result
    }

    /// 别的卡片让开多少
    func yield(_ index: Int) -> CGFloat {
        guard let lifted, let height = short[lifted] else { return 0 }
        if from < to, (from + 1)...to ~= index { return -(height + spacing) }
        if to < from, to..<from ~= index { return height + spacing }
        return 0
    }

    /// 卡片的下沿过了下面那张的一半，或者上沿过了上面那张的一半，就换过去
    nonisolated static func target(from i: Int, shift: CGFloat, heights: [CGFloat], spacing: CGFloat) -> Int {
        var tops: [CGFloat] = [], y: CGFloat = 0
        for h in heights {
            tops.append(y)
            y += h + spacing
        }
        let top = tops[i] + shift, bottom = top + heights[i]
        return heights.indices.last { $0 > i && bottom > tops[$0] + heights[$0] / 2 } ?? heights.indices.first { $0 < i && top < tops[$0] + heights[$0] / 2 } ?? i
    }

    /// 离上下边缘多近，一秒滚多远
    nonisolated static func speed(at y: CGFloat, in visible: ClosedRange<CGFloat>) -> CGFloat {
        let zone: CGFloat = 80, up = (visible.lowerBound + zone - y) / zone, down = (y - visible.upperBound + zone) / zone
        return up > 0 ? -700 * min(1, up) : down > 0 ? 700 * min(1, down) : 0
    }

    // MARK: 每一帧

    private final class Ticker: NSObject {
        weak var mover: RowMover?
        init(_ mover: RowMover) { self.mover = mover }
        @MainActor @objc func tick(_ link: CADisplayLink) { if let mover { mover.tick(link.targetTimestamp - link.timestamp) } else { link.invalidate() } }
    }

    private func tick(_ time: CFTimeInterval) {
        guard lifted != nil, let scroll else { return }
        let inset = scroll.adjustedContentInset, offset = scroll.contentOffset.y
        let visible = inset.top...max(inset.top, scroll.bounds.height - inset.bottom)
        let speed = Self.speed(at: scroll.convert(finger, from: nil).y - offset, in: visible)
        if speed != 0 {
            // 滚到第一张、最后一张露出来为止
            let room = 16.0, first = min(offset, bounds.lowerBound - room - visible.lowerBound), last = max(offset, bounds.upperBound + room - visible.upperBound)
            scroll.contentOffset.y = min(last, max(first, offset + speed * time))
        }
        let new = scroll.convert(finger, from: nil).y - start
        if abs(new - shift) > 0.1 { shift = new }
        let target = Self.target(from: from, shift: shift, heights: ids.map { short[$0] ?? 0 }, spacing: spacing)
        if target != to { to = target }
    }

    /// 上面展开的卡片多了或少了，跟着滚一点，松手的那张留在原地
    private func keepInPlace(_ move: (from: Int, to: Int)) {
        guard let scroll else { return }
        var order = ids
        order.insert(order.remove(at: move.from), at: move.to)
        let above = order[..<move.to].reduce(0) { $0 + max(0, (full[$1] ?? 0) - (short[$1] ?? 0)) }, delta = above - gapAbove
        guard abs(delta) > 1 else { return }
        let inset = scroll.adjustedContentInset, lowest = -inset.top, highest = max(lowest, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        let y = min(highest, max(lowest, scroll.contentOffset.y + delta))
        if let slide = Moves.slide { UIView.animate(slide) { scroll.contentOffset.y = y } } else { scroll.contentOffset.y = y }
    }
}

// MARK: - 画面

private struct MovableRow: ViewModifier {
    let id: AnyHashable
    let index: Int
    let mover: RowMover
    let canMove: Bool
    let onDrop: ((from: Int, to: Int)) -> Void

    func body(content: Content) -> some View {
        let isLifted = mover.lifted == id, yield = isLifted ? 0 : mover.yield(index)
        content
            .background { if isLifted { RoundedRectangle(cornerRadius: 18).fill(Color.fill2).shadow(color: .popShadow, radius: 14, y: 9) } }
            .scaleEffect(isLifted && !Moves.isPlain ? 1.03 : 1)
            .offset(y: yield)
            .animation(Moves.slide, value: yield)
            .offset(y: isLifted ? mover.shift : 0)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if mover.lifted == nil { mover.full[id] = $0 } }
            .gesture(Hold(isOn: canMove) { local, finger in
                withAnimation(Moves.slide) { mover.lift(id, at: local, finger: finger) }
            } onMove: { mover.drag(to: $0) } onEnd: { cancelled in
                withAnimation(Moves.slide) { onDrop(mover.drop(cancelled: cancelled)) }
            })
            // 要放在最外面，里面的会被手势那层挡掉
            .zIndex(isLifted ? 1 : 0)
    }
}

extension View {
    /// 按住这一行就能拖。index 是它现在排第几
    func movable(_ id: AnyHashable, at index: Int, by mover: RowMover, canMove: Bool, onDrop: @escaping ((from: Int, to: Int)) -> Void) -> some View { modifier(MovableRow(id: id, index: index, mover: mover, canMove: canMove, onDrop: onDrop)) }

    /// 加在装着这些行的一列上：拿起和换位时轻震一下，并告诉它在哪个滚动页面里
    func moves(_ mover: RowMover) -> some View {
        background { ScrollFinder { mover.scroll = $0 }.accessibilityHidden(true) }
            .sensoryFeedback(.impact(weight: .medium), trigger: mover.lifted) { $1 != nil }
            .sensoryFeedback(.selection, trigger: mover.to) { _, _ in mover.lifted != nil }
    }
}

private struct ScrollFinder: UIViewRepresentable {
    let found: (UIScrollView?) -> Void
    final class Finder: UIView {
        var found: (UIScrollView?) -> Void = { _ in }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let v = view, !(v is UIScrollView) { view = v.superview }
            found(window == nil ? nil : view as? UIScrollView)
        }
    }
    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        view.found = found
        return view
    }
    func updateUIView(_ view: Finder, context: Context) {}
}

/// 按住 0.3 秒算拿起。先动了手指就是滚动，不抢；按在输入框和菜单上也不算
private struct Hold: UIGestureRecognizerRepresentable {
    let isOn: Bool
    /// 按在卡片的哪里，手指在屏幕的哪里。拿不起来返回 false
    let onLift: (CGFloat, CGPoint) -> Bool
    let onMove: (CGPoint) -> Void
    let onEnd: (Bool) -> Void

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOn = false
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isOn else { return false }
            var view = touch.view
            while let v = view, !(v is UIScrollView) {
                if v is UIControl || v is UITextView { return false }
                view = v.superview
            }
            return true
        }
        /// 动作名本身是个按钮。让它等「按住」先落空：短按一抬手就落空，点按不会变慢；拿起来了，这一下就不再算点按。
        /// 滚动不等，手指一动就滚
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { !(other is UIPanGestureRecognizer) }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.3
        hold.delegate = context.coordinator
        context.coordinator.isOn = isOn
        return hold
    }
    func updateUIGestureRecognizer(_ hold: UILongPressGestureRecognizer, context: Context) { context.coordinator.isOn = isOn }

    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        let finger = hold.location(in: nil)
        switch hold.state {
        case .began: if !onLift(context.converter.localLocation.y, finger) { hold.state = .cancelled }
        case .changed: onMove(finger)
        case .ended: onEnd(false)
        case .cancelled, .failed: onEnd(true)
        default: break
        }
    }
}
