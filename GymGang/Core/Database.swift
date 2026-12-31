import Foundation
import SwiftData

/// 后台读数据库统一走这里。
///
/// 后台读到一半时，主线程如果删掉并保存了同一条记录，SwiftData 会直接崩溃，没法捕获。
/// 所以主线程要存的改动里有删除时（包括自动保存），先等后台读完；保存期间新的后台读取排队等候。
/// 没有删除的不等：读的那边最多有几条是旧的，不会崩溃。记一组、加减重量都是这种，
/// 不能因为后台正好在同步、在读几年的历史就卡住。
/// `work` 里只能返回值类型，不能把模型对象带出来，也不能在里面再调用 `read`。
enum Database {
    static func read<T>(_ container: ModelContainer, _ work: (ModelContext) throws -> T) rethrows -> T {
        gate.beginRead()
        defer { gate.endRead() }
        return try work(ModelContext(container))
    }

    /// 后台批量写入（恢复备份、导入）。期间后台读取排队，不阻塞主线程。
    static func write<T>(_ container: ModelContainer, _ work: (ModelContext) throws -> T) rethrows -> T {
        gate.beginBackgroundWrite()
        defer { gate.endBackgroundWrite() }
        return try work(ModelContext(container))
    }

    /// 启动时调用一次，开始监听主线程的保存
    static func activate() { _ = gate }

    private static let gate = Gate()

    private final class Gate: @unchecked Sendable {
        private let condition = NSCondition()
        private var readers = 0
        private var mainWaiting = false
        private var mainWriting = false
        private var backgroundWriting = false

        init() {
            let center = NotificationCenter.default
            // queue 为空时在保存的那个线程同步回调，正好卡在真正写入之前
            center.addObserver(forName: ModelContext.willSave, object: nil, queue: nil) { [unowned self] note in
                guard Thread.isMainThread else { return }
                // 看不出来是哪个 context 的，按有删除算
                if let context = note.object as? ModelContext, context.deletedModelsArray.isEmpty { return }
                beginMainWrite()
            }
            center.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [unowned self] _ in
                if Thread.isMainThread { endMainWrite() }
            }
        }

        func beginRead() {
            condition.lock()
            while mainWaiting || mainWriting || backgroundWriting { condition.wait() }
            readers += 1
            condition.unlock()
        }

        func endRead() { update { readers -= 1 } }

        func beginBackgroundWrite() {
            condition.lock()
            while backgroundWriting || readers > 0 { condition.wait() }
            backgroundWriting = true
            condition.unlock()
        }

        func endBackgroundWrite() { update { backgroundWriting = false } }

        private func beginMainWrite() {
            condition.lock()
            mainWaiting = true
            while readers > 0 { condition.wait() }
            mainWaiting = false
            mainWriting = true
            condition.unlock()
            // 保存失败时不会有 didSave。保存是同步的，轮到下一个主线程任务时一定已经结束。
            DispatchQueue.main.async { [self] in endMainWrite() }
        }

        private func endMainWrite() { update { mainWriting = false } }

        private func update(_ change: () -> Void) {
            condition.lock()
            change()
            condition.broadcast()
            condition.unlock()
        }
    }
}
