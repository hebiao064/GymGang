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

    /// 真的有两个以上动作的超级组；只剩一个动作的不算
    static func valid(_ ids: [String]) -> Set<String> { Set(ids.filter { id in !id.isEmpty && ids.count { $0 == id } > 1 }) }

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
        struct Step {
            var isWarmup: Bool
            var isDone: Bool
            /// 什么时候做完的
            var at: Date?
        }
        var superset = ""
        /// 手表上点了跳过
        var isSkipped = false
        var steps: [Step]

        /// 接下来要做的一组；都做完了为空
        var pending: Step? { isSkipped ? nil : steps.first { !$0.isDone } }
        func last(isWarmup: Bool) -> Date? { steps.filter { $0.isDone && $0.isWarmup == isWarmup }.compactMap(\.at).max() }
    }

    /// 刚从一个没做完的动作换过来做了一组，多半是想两个轮着做。返回刚做的和换过来之前的那个；不用问时为空。
    /// 刚说了不轮着做（declinedAt），这次休息就不再问
    static func partner(_ entries: [Member], declinedAt: Date) -> (last: Int, partner: Int)? {
        let recent = entries.indices.flatMap { i in entries[i].steps.filter(\.isDone).map { (entry: i, at: $0.at ?? .distantPast) } }.sorted { $0.at > $1.at }.prefix(2)
        guard recent.count == 2, recent[0].entry != recent[1].entry, recent[0].at > declinedAt,
              recent.allSatisfy({ entries[$0.entry].superset.isEmpty && entries[$0.entry].pending != nil }) else { return nil }
        return (recent[0].entry, recent[1].entry)
    }

    /// 一组里接下来轮到谁：从刚做的那个往后轮。半路才组成一组的，两边做过的组数不一样，不能按谁做得少来挑。
    /// 热身不占一轮：先把热身轮完，再从最后做完的正式组往后轮；一组正式组都没做过，就从第一个动作开始
    static func next(_ group: [Member]) -> Int? {
        func turn(after last: Int, _ isPending: (Member) -> Bool) -> Int? {
            (Array(group.indices.dropFirst(last + 1)) + Array(group.indices.prefix(last + 1))).first { isPending(group[$0]) }
        }
        func latest(isWarmup: Bool) -> (entry: Int, at: Date)? { group.indices.compactMap { i in group[i].last(isWarmup: isWarmup).map { (i, $0) } }.max { $0.1 < $1.1 } }
        let warmup = latest(isWarmup: true), work = latest(isWarmup: false)
        if let warmup, warmup.at > work?.at ?? .distantPast, let next = turn(after: warmup.entry, { $0.pending?.isWarmup == true }) { return next }
        return work.map { turn(after: $0.entry) { $0.pending != nil } } ?? group.firstIndex { $0.pending != nil }
    }

    /// 读屏念的：「超级组，杠铃卧推和哑铃侧平举」
    static func spoken(_ names: [String]) -> String { tr("超级组") + tr("，") + names.formatted(.list(type: .and).locale(.app)) }
}
