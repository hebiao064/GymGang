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
        enum Phase: String, Codable { case listening, check, logged, failed }
        var phase: Phase
        /// 听到的话、要确认的成绩、已记下的成绩或失败原因
        var text: String
        /// 成绩属于哪个动作
        var exercise: String?
    }
    var workoutName: String
    var startedAt: Date
}
#endif
