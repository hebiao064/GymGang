import SwiftUI

/// 练完那一刻：总重量滚到位，练到的部位依次亮，每组的绿点依次弹出，破了纪录的一行盖上「新纪录」，扫过一道光。
/// 每样东西的样子都从同一个时间算出来，所以随时能直接跳到最后；播完以后和没有动画时一模一样
enum Celebration {
    /// 不用播，或者播完了：最终的样子
    nonisolated static let over = 1000.0
    /// 全部播完要几秒。省电时只滚数字
    static let length = 2.1, shortLength = 1.2

    /// 总重量从左数第 place 位滚到了第几格。从 0 开始往上滚，小的数字多滚一圈，不然看不出在滚
    static func turn(_ digit: Int, place: Int, at time: Double) -> Double {
        let end = Double(place > 0 && digit < 5 ? digit + 10 : digit), t = time - 0.05 - Double(place) * 0.04
        return t <= 0 ? 0 : t > 1 ? end : Spring(duration: 0.7, bounce: 0.12).value(target: end, time: t)
    }
    /// 按练得多少排第 index 的部位亮了几成
    static func light(_ index: Int, of count: Int, at time: Double) -> Double {
        let t = min(1, max(0, (time - 0.2 - Double(index) * min(0.14, 0.7 / Double(max(1, count)))) / 0.3))
        return t * t * (3 - 2 * t)
    }
    /// 整页第 index 个点弹到多大
    static func dot(_ index: Int, of count: Int, at time: Double) -> Double { pop(time - 0.45 - Double(index) * min(0.07, 0.7 / Double(max(1, count)))) }

    /// 盖第 index 个「新纪录」过了几秒，还没盖是负的
    private static func stamped(_ index: Int, at time: Double) -> Double { time - 1.25 - Double(min(index, 3)) * 0.1 }
    static func isStamped(_ index: Int, at time: Double) -> Bool { stamped(index, at: time) > 0 }
    /// 从大到小落下来
    static func stamp(_ index: Int, at time: Double) -> (scale: Double, opacity: Double) {
        let t = stamped(index, at: time)
        return (1.8 - 0.8 * pop(t), min(1, max(0, t / 0.12)))
    }
    /// 光扫到这一行的哪里，0 是最左，1 是最右。没在扫就是空的
    static func shine(_ index: Int, at time: Double) -> Double? {
        let t = (stamped(index, at: time) - 0.12) / 0.4
        return 0..<1 ~= t ? 1.6 * t - 0.3 : nil
    }

    /// 0.3 秒弹到位，稍微过一点再回来
    private static func pop(_ t: Double) -> Double { t <= 0 ? 0 : t > 0.8 ? 1 : Spring(duration: 0.3, bounce: 0.3).value(target: 1, time: t) }

    private static let key = "celebrated"
    /// 每一场只播一次，重新打开 App 也不重播。接着练又多做了几组，成绩变了，才再播一次
    @MainActor static func isDue(_ workout: Workout, in store: UserDefaults = .standard) -> Bool {
        let mark = "\(workout.id.uuidString) \(workout.completedSets.count)"
        guard store.string(forKey: key) != mark else { return false }
        store.set(mark, forKey: key)
        return true
    }
}

/// 跟着时间一帧一帧重画的一小块。时间在外面用动画推，外面的页面不用跟着重算
struct Playing<Content: View>: View, Animatable {
    var time: Double
    @ViewBuilder let content: (Double) -> Content
    var animatableData: Double { get { time } set { time = newValue } }
    var body: some View { content(time) }
}

/// 滚到位的大数字。真正的字一直在，位置和大小都由它定，读屏也读它；滚的时候只是先不显示
struct RollingNumber: View {
    let text: String, time: Double

    var body: some View {
        Playing(time: time) { time in
            let isRolling = time < Celebration.shortLength
            Text(text).foregroundStyle(isRolling ? .clear : Color.ink).overlay(alignment: .topLeading) {
                if time <= 0 {
                    // 这一页刚出来的第一帧只写一行 0，滚轮等下一帧再搭，不拖慢打开
                    Text(String(text.map { $0.isWholeNumber ? "0" : $0 })).foregroundStyle(Color.ink).accessibilityHidden(true)
                } else if isRolling {
                    GeometryReader { geo in
                        // 一行放不下时真正的字会缩小，跟着缩
                        HStack(spacing: 0) { ForEach(Array(text.enumerated()), id: \.offset) { place, letter in cell(letter, place, time) } }
                            .fixedSize()
                            .visualEffect { [room = geo.size.width] wheels, own in wheels.scaleEffect(min(1, room / max(1, own.size.width)), anchor: .topLeading) }
                    }
                    .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private func cell(_ letter: Character, _ place: Int, _ time: Double) -> some View {
        if let digit = letter.wholeNumberValue {
            let turn = Celebration.turn(digit, place: place, at: time), step = Int(turn), part = turn - Double(step)
            Text(String(letter)).foregroundStyle(.clear)
                .overlay {
                    face(step).visualEffect { face, geo in face.offset(y: -geo.size.height * part) }
                    face(step + 1).visualEffect { face, geo in face.offset(y: geo.size.height * (1 - part)) }
                }
                // 上下两头渐渐淡掉，不像被一刀切断
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.13), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom).padding(.horizontal, -8) }
        } else {
            Text(String(letter))
        }
    }
    private func face(_ step: Int) -> some View { Text("\(step % 10)").foregroundStyle(Color.ink).fixedSize() }
}

/// 手指一碰到就告诉一声。自己不占用触摸，底下的按钮、滚动、输入框照常
struct TouchDown: UIGestureRecognizerRepresentable {
    let action: () -> Void
    func makeUIGestureRecognizer(context: Context) -> Watcher { Watcher() }
    func updateUIGestureRecognizer(_ recognizer: Watcher, context: Context) { recognizer.action = action }

    final class Watcher: UIGestureRecognizer {
        var action: (() -> Void)?
        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            (cancelsTouchesInView, delaysTouchesBegan, delaysTouchesEnded) = (false, false, false)
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            action?()
            state = .failed
        }
    }
}
