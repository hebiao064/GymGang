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

        /// 倒计时区间；不在倒计时则为 nil
        var countdown: ClosedRange<Date>? {
            guard let restStart, let restEnd, restStart < restEnd else { return nil }
            return restStart...restEnd
        }
    }
    var workoutName: String
    var startedAt: Date
}
#endif
