import Foundation

/// 超级组的规则，手机和手表共用
enum SupersetRule {
    struct Progress {
        var done: Int
        var total: Int
    }

    /// 刚做完一组后，这一轮是否所有动作都做到了。组数少的动作做完就不再等它。
    static func roundFinished(current: Progress, others: [Progress]) -> Bool {
        others.allSatisfy { $0.done >= min(current.done, $0.total) }
    }

    /// 按出现顺序给超级组编号 A、B、C…；只剩一个动作的不算
    static func letters(_ ids: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for id in ids where !id.isEmpty && result[id] == nil && ids.filter({ $0 == id }).count > 1 {
            result[id] = String(UnicodeScalar(UInt8(65 + result.count % 26)))
        }
        return result
    }

    /// 总结页、历史和动态里都用它：「超级组 A · 2 个动作」
    static func title(_ letter: String, count: Int) -> String { tr("超级组 \(letter) · \(count) 个动作") }

    /// 新的排列顺序：把同组动作集中到组内第一个动作之后，其余相对顺序不变
    static func gathered(_ ids: [String], group: String) -> [Int] {
        let members = ids.indices.filter { ids[$0] == group }
        guard let first = members.first, !group.isEmpty else { return Array(ids.indices) }
        let others = ids.indices.filter { ids[$0] != group }
        return others.filter { $0 < first } + members + others.filter { $0 > first }
    }

    /// 一个动作现在练到哪，手机和手表各自换算成它再判断
    struct Member {
        var superset = ""
        /// 还有没做的组
        var isPending: Bool
        /// 每组是什么时候做完的
        var done: [Date]
    }

    /// 刚从一个没做完的动作换过来做了一组，多半是想两个轮着做。返回刚做的和换过来之前的那个；不用问时为空
    static func partner(_ entries: [Member]) -> (last: Int, partner: Int)? {
        let recent = entries.indices.flatMap { i in entries[i].done.map { (entry: i, at: $0) } }.sorted { $0.at > $1.at }.prefix(2).map(\.entry)
        guard recent.count == 2, recent[0] != recent[1], recent.allSatisfy({ entries[$0].superset.isEmpty && entries[$0].isPending }) else { return nil }
        return (recent[0], recent[1])
    }

    /// 组里接下来轮到谁：从刚做的那个往后轮。半路才组成一组的，两边做过的组数不一样，不能按谁做得少来挑
    static func turn(after last: Int, isPending: [Bool]) -> Int? {
        (Array(isPending.indices.dropFirst(last + 1)) + Array(isPending.indices.prefix(last + 1))).first { isPending[$0] }
    }
}
