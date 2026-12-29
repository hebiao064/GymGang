import Metal
import os
import UIKit

/// 画人偶要用 GPU，App 在后台时系统不让用，画了也是空的。要画之前都先来这里问：
/// 不在前台就等着；没画成就隔一会儿再试，越隔越久；试了几次都不行，等下次回到前台再说
@MainActor
final class MotionGate {
    static let shared = MotionGate()

    /// last 是最后交给 GPU 的活
    private struct State {
        var isOpen: Bool
        var last: MTLCommandBuffer?
    }
    private let state: OSAllocatedUnfairLock<State>
    private var waiting: [AsyncStream<Never>.Continuation] = []
    private let pauses: [Duration]
    nonisolated var isOpen: Bool { state.withLock { $0.isOpen } }

    /// isOpen 为空时跟着 App 的前后台走
    init(isOpen: Bool? = nil, pauses: [Duration] = [.milliseconds(300), .seconds(1), .seconds(3), .seconds(10)]) {
        self.pauses = pauses
        state = .init(uncheckedState: State(isOpen: isOpen ?? (UIApplication.shared.applicationState != .background)))
        guard isOpen == nil else { return }
        for (name, isOpen) in [(UIApplication.didEnterBackgroundNotification, false), (UIApplication.willEnterForegroundNotification, true), (UIApplication.didBecomeActiveNotification, true)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.set(isOpen) } }
        }
    }

    func set(_ isOpen: Bool) {
        guard isOpen != self.isOpen else { return }
        let last = state.withLockUnchecked { state in
            defer { state = State(isOpen: isOpen) }
            return state.last
        }
        // 已经交出去的，等系统排好队再退到后台；不等画完
        guard isOpen else { last?.waitUntilScheduled(); return }
        waiting.forEach { $0.finish() }
        waiting = []
    }

    /// 把画好的命令交给 GPU。所有人偶图都从这里交：看是不是在前台和交出去用同一把锁，算到一半退到后台的就不会再交。没交成时返回假
    nonisolated func commit(_ commands: MTLCommandBuffer) -> Bool {
        state.withLockUnchecked { state in
            guard state.isOpen else { return false }
            commands.commit()
            state.last = commands
            return true
        }
    }

    /// 等下一次回到前台。任务取消了也会醒
    private func nextOpening() async {
        let (stream, end) = AsyncStream.makeStream(of: Never.self)
        waiting.append(end)
        for await _ in stream {}
    }

    /// 歇一会儿；在后台的话等回到前台
    func rest(_ pause: Duration) async {
        if isOpen { try? await Task.sleep(for: pause) }
        if !isOpen, !Task.isCancelled { await nextOpening() }
    }

    /// 在 queue 上做 work，返回空就是没画成。任务取消时返回空；keepsTrying 为假时试两次就算了
    func draw<T>(on queue: DispatchQueue, keepsTrying: Bool = true, _ work: @escaping () -> T?) async -> T? {
        while !Task.isCancelled {
            if !isOpen { await nextOpening() }
            for pause in [.zero] + pauses.prefix(keepsTrying ? pauses.count : 1) {
                if pause > .zero { try? await Task.sleep(for: pause) }
                guard !Task.isCancelled, isOpen else { break }
                if let result = await attempt(queue, work) { return result }
            }
            guard keepsTrying else { return nil }
            if !Task.isCancelled, isOpen { await nextOpening() }
        }
        return nil
    }

    /// 排到的时候已经不要了，或者刚退到后台，就不画
    private func attempt<T>(_ queue: DispatchQueue, _ work: @escaping () -> T?) async -> T? {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                queue.async { [self] in done.resume(returning: isOpen && !cancelled.withLock { $0 } ? work() : nil) }
            }
        } onCancel: { cancelled.withLock { $0 = true } }
    }
}
