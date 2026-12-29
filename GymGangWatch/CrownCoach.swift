import SwiftUI

/// 显示表冠引导：记住进度，夸一句和再次提醒的时间也在这里数
@MainActor @Observable
final class CrownCoach {
    static let shared = CrownCoach()
    enum Line: Equatable { case turn, praise, tapWeight }

    private static let file = "crown-guide.json"
    private var guide: CrownGuide
    private var isPraising = false
    private var isReminding = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var spoken: Set<String> = []

    private init() {
        guide = LocalFiles.load(CrownGuide.self, from: Self.file) ?? CrownGuide()
        #if DEBUG
        // 预览里默认当作学过了，-guide YES 时从头出现，-guide skipped 时当作一直没转过
        if WatchDemo.isEnabled { guide = WatchDemo.guide }
        #endif
    }

    func line(isWeight: Bool, hasWeight: Bool) -> Line? {
        if isPraising { return .praise }
        if isReminding { return .turn }
        return switch guide.hint(isWeight: isWeight, hasWeight: hasWeight) {
        case .turn: .turn
        case .tapWeight: .tapWeight
        case nil: nil
        }
    }

    func appear(on set: String) { change { $0.appear(on: set) } }

    func turned(isWeight: Bool, hasWeight: Bool) {
        var praise = false
        change { praise = $0.turned(isWeight: isWeight, hasWeight: hasWeight) }
        guard praise || isReminding || timer != nil, !isPraising else { return }
        let praises = praise || isReminding
        stop()
        guard praises else { return }
        isPraising = true
        timer = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            if !Task.isCancelled { stop() }
        }
    }

    /// 点了某一格。从来没转过表冠的，停 3 秒还没转就再提示一下
    func tapped() {
        guard guide.shouldRemind, !isReminding else { return }
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            isReminding = true
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { stop() }
        }
    }

    func completed() {
        stop()
        change { $0.completed() }
    }

    /// 离开这一页：没显示出来的提醒不再出现
    func stop() {
        timer?.cancel()
        timer = nil
        isPraising = false
        isReminding = false
    }

    /// 读屏每句只念一次
    func speak(_ text: String) {
        guard spoken.insert(text).inserted else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    private func change(_ body: (inout CrownGuide) -> Void) {
        let old = guide
        body(&guide)
        if guide != old { LocalFiles.save(guide, to: Self.file) }
    }
}

/// 贴着屏幕边、靠表冠那一侧的上下箭头，轻轻动，提示往哪儿转
struct CrownArrow: View {
    static let width = 9.0
    /// 表冠在哪一侧，跟着手表的佩戴设置走
    static var edge: Alignment { WKInterfaceDevice.current().crownOrientation == .left ? .leading : .trailing }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDown = false

    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 4)); p.addLine(to: CGPoint(x: 3.5, y: 0)); p.addLine(to: CGPoint(x: 7, y: 4))
            p.move(to: CGPoint(x: 3.5, y: 0)); p.addLine(to: CGPoint(x: 3.5, y: 36))
            p.move(to: CGPoint(x: 0, y: 32)); p.addLine(to: CGPoint(x: 3.5, y: 36)); p.addLine(to: CGPoint(x: 7, y: 32))
        }
        .stroke(Color.brand, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .frame(width: 7, height: 36)
        .frame(width: Self.width)
        .offset(y: reduceMotion ? 0 : isDown ? 4 : -4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) { isDown = true }
        }
    }
}

/// 轻轻闪的边框，请人点这一格
struct CallingBorder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBright = false

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.brand, lineWidth: 2)
            .opacity(isBright || reduceMotion ? 0.9 : 0.15)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { isBright = true }
            }
    }
}
