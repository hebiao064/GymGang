#if os(iOS)
import ActivityKit
import Foundation

struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 休息结束时刻；正计时休息和做组时为 nil
        var restEnd: Date?
        /// 休息开始时刻；nil 表示正在做组
        var restStart: Date?
        var exercise: String
        var detail: String
        /// 语音记组的状态；没在用时为 nil
        var voice: Voice?

        /// 倒计时区间；不在倒计时则为 nil
        var countdown: ClosedRange<Date>? {
            guard let restStart, let restEnd, restStart < restEnd else { return nil }
            return restStart...restEnd
        }
    }
    struct Voice: Codable, Hashable {
        enum Phase: String, Codable {
            case listening, failed
            /// 做好了，正在问要不要撤销
            case logged
            /// 过了撤销时间，或者是在回答问题
            case answer
            /// 没把握，等用户再说一句
            case question
            /// 要改长期计划，等用户打开 App 确认
            case confirm
        }
        var phase: Phase
        /// 听到的话、做了什么或失败原因
        var text: String
        /// 说的是哪个动作
        var exercise: String?
        /// 问到什么时候为止
        var until: Date?
        /// 只是填好了重量和次数，还没做：不画勾
        var isFilled: Bool?
    }
    var workoutName: String
    var startedAt: Date
}
#endif
