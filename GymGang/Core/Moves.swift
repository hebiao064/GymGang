import SwiftUI
import UIKit

/// 画面怎么动。打开了「减弱动态效果」就直接切换；省电时只留看得出东西去了哪的
@MainActor
enum Moves {
    static var isOff: Bool { UIAccessibility.isReduceMotionEnabled }
    static var isPlain: Bool { isOff || ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// 滑到下一组、让位、落下
    static var slide: Animation? { isOff ? nil : isPlain ? .easeOut(duration: 0.18) : .snappy(duration: 0.32, extraBounce: 0.04) }
    /// 只为好看的：滚数字、滑杠铃片、画对勾
    static func extra(_ animation: Animation) -> Animation? { isPlain ? nil : animation }
}

// MARK: - 数字

/// 数字变了就逐位滚过去，变大往上，变小往下。点得快、按住不放时滚得更短，马上就是最新的数，不排队
private struct RollingDigits: ViewModifier {
    let value: Double
    @State private var pace = Pace()

    func body(content: Content) -> some View {
        content.contentTransition(.numericText(value: value)).transaction(value: value) {
            let isQuick = pace.isQuick()
            $0.animation = Moves.extra(.snappy(duration: isQuick ? 0.14 : 0.3, extraBounce: isQuick ? 0 : 0.05))
        }
    }
}
extension View {
    func rolls(_ value: Double) -> some View { modifier(RollingDigits(value: value)) }
}

// MARK: - 按下

/// 加减号：按下去缩一下，松手弹回来
struct StepKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        configuration.label
            .scaleEffect(isPressed && !Moves.isOff ? 0.76 : 1)
            .opacity(isPressed ? 0.6 : 1)
            .animation(isPressed ? .easeOut(duration: 0.05) : Moves.extra(.spring(duration: 0.3, bounce: 0.4)), value: isPressed)
    }
}

/// 对勾从左到右画出来
struct DrawnIn: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View { content.wiped(phase.isIdentity ? 1 : 0) }
}
extension View {
    nonisolated fileprivate func wiped(_ part: Double) -> some View { mask(alignment: .leading) { Rectangle().scaleEffect(x: part, anchor: .leading).padding(-2) } }
}

/// 一出现就从左到右画出来
private struct DrawsIn: ViewModifier {
    @State private var part = Moves.isPlain ? 1.0 : 0
    func body(content: Content) -> some View { content.wiped(part).onAppear { withAnimation(.easeOut(duration: 0.26).delay(0.06)) { part = 1 } } }
}
extension View { func drawsIn() -> some View { modifier(DrawsIn()) } }

/// 刚出现时先停在起点，再走到位。状态放在这里面，只有它自己重画，页面不用多算一遍
private struct Enters: ViewModifier {
    let scale: CGFloat, dy: CGFloat, start: CGPoint?
    @State var isIn: Bool

    func body(content: Content) -> some View {
        let start = isIn ? nil : start
        content
            .scaleEffect(isIn ? 1 : scale)
            .visualEffect { content, geo in
                let end = geo.frame(in: .global), from = start ?? CGPoint(x: end.midX, y: end.midY)
                return content.offset(x: from.x - end.midX, y: from.y - end.midY)
            }
            .offset(y: isIn ? 0 : dy)
            .animation(Moves.slide, value: isIn)
            .onAppear { isIn = true }
    }
}
extension View {
    /// 从小一点、低一点，或者屏幕上的 start 那里过来。isOn 是假就直接在原位
    func enters(_ isOn: Bool, scale: CGFloat = 1, dy: CGFloat = 0, from start: CGPoint? = nil) -> some View { modifier(Enters(scale: scale, dy: dy, start: start, isIn: !isOn || Moves.isPlain)) }
}

/// 按下的那一刻，图标重新画一遍
struct RedrawnIcon: LabelStyle {
    let isPressed: Bool
    @State private var presses = 0

    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: {
            configuration.icon.keyframeAnimator(initialValue: 1.0, trigger: presses) { icon, part in icon.wiped(part) } keyframes: { _ in
                MoveKeyframe(0)
                CubicKeyframe(1, duration: 0.14)
            }
        }
        .onChange(of: isPressed) { if isPressed, !Moves.isPlain { presses += 1 } }
    }
}

/// 「完成」一组：手指一碰就沉下去，对勾重新画一遍，松手弹回来
extension View {
    func sinks(_ isPressed: Bool) -> some View {
        labelStyle(RedrawnIcon(isPressed: isPressed))
            .scaleEffect(isPressed && !Moves.isOff ? 0.975 : 1)
            .animation(isPressed ? .easeOut(duration: 0.05) : Moves.extra(.spring(duration: 0.32, bounce: 0.45)), value: isPressed)
    }
}
