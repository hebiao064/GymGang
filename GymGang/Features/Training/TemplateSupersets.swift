import Foundation

/// 练的时候谁和谁轮着做，和模板里的比。真的轮着做过才算：组里一组正式组都没做的，跟着模板里原来的，不算加进来，也不算拿出去
struct TemplateSupersets {
    struct Change {
        var id: String, title: String, detail: String
        /// 改完各在哪一组，空的不在超级组里：做了的是训练里第几个动作，没做的是模板里第几项
        var entries: [Int: String], idle: [Int: String]
        /// 多了轮着做的，组里按做的先后排；只是拿出去几个的，照原来的顺序
        var isFormed: Bool
    }
    /// 训练里第几个动作 → 它在哪一组。没有轮着做的不在里面
    private(set) var groups: [Int: String] = [:]
    private(set) var changes: [Change] = []

    /// - template: 模板里每一项的超级组编号
    /// - done: 训练里第几个动作 → 模板里第几项；added 是新加的。都做过正式组
    /// - idle: 模板里第几项 → 训练里的编号，还在训练里、但没做正式组的。两边都没有的，是删掉了，或者手表没说
    init(_ facts: TemplateFacts, template: [String], done: [Int: Int], added: [Int], idle: [Int: String], names: (_ entry: Int) -> String, rowNames: (_ row: Int) -> String) {
        let valid = SupersetRule.valid(template), was = template.map { valid.contains($0) ? $0 : "" }
        let all = (Array(done.keys) + added).sorted(), doneRows = Set(done.values)
        func isTogether(_ a: String?, _ b: String?) -> Bool { a.map { !$0.isEmpty && $0 == b } ?? false }
        /// 模板里和它一组、这次没做的
        func idleMates(_ row: Int) -> [Int] { was.indices.filter { !doneRows.contains($0) && isTogether(was[$0], was[row]) } }

        for e in all {
            let id = facts.entries[e].superset
            guard !id.isEmpty else { continue }
            if all.contains(where: { $0 != e && facts.entries[$0].superset == id }) || done[e].map({ idleMates($0).contains { (idle[$0] ?? id) == id } }) == true { groups[e] = id }
        }
        let groups = groups
        func old(_ e: Int) -> String? { done[e].map { was[$0] } }

        var left = all
        while !left.isEmpty {
            // 现在一组的、模板里一组的，都连在一起看
            var part = [left.removeFirst()], i = 0
            while i < part.count {
                let near = left.filter { isTogether(groups[$0], groups[part[i]]) || isTogether(old($0), old(part[i])) }
                left.removeAll(where: near.contains)
                part += near
                i += 1
            }
            part.sort()
            // 自己改过、而且和现在的模板不一样才算。开始时什么样不知道的，就当模板没变过
            let own = part.filter { done[$0] != nil }
            let moved = own.indices.flatMap { i in own[(i + 1)...].map { (own[i], $0) } }.filter { a, b in
                let now = isTogether(groups[a], groups[b]), planned = isTogether(old(a), old(b)), began = (facts.entries[a].beganSuperset, facts.entries[b].beganSuperset)
                return now != planned && now != (began.0 == nil || began.1 == nil ? planned : isTogether(began.0, began.1))
            }
            guard !moved.isEmpty else { continue }

            // 没做的跟着谁：练的时候还在一起的；没说清楚的，跟着没散开的那几个
            var rest: [Int: String] = [:]
            for row in Set(own.flatMap { idleMates(done[$0]!) }) {
                let mates = own.filter { isTogether(old($0), was[row]) }.map { groups[$0] ?? "" }, mine = idle[row] ?? ""
                if mates.contains(mine) || idleMates(row).contains(where: { $0 != row && isTogether(idle[$0], mine) }) { rest[row] = mine } else {
                    rest[row] = Set(mates).count == 1 || idle[row] == nil ? mates.first { !$0.isEmpty } ?? "" : ""
                }
            }

            struct Item { var name: String, was: String, now: String }
            let items = part.map { Item(name: names($0), was: old($0) ?? "", now: groups[$0] ?? "") } + rest.keys.sorted().map { Item(name: rowNames($0), was: was[$0], now: rest[$0]!) }
            let ids = items.map(\.now).reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
            let before = Set(items.map(\.was)).subtracting([""]).count
            let joined = items.filter { $0.was.isEmpty && !$0.now.isEmpty }.map(\.name), gone = items.filter { !$0.was.isEmpty && $0.now.isEmpty }.map(\.name)
            func list(_ names: [String]) -> String { names.joined(separator: tr("、", "separator")) }
            let members = ids.map { id in items.filter { $0.now == id }.map(\.name) }, whole = members.map { $0.joined(separator: " + ") }.joined(separator: tr("，"))
            let (title, detail) = if ids.isEmpty { (gone.joined(separator: " + "), tr("不再是超级组")) }
                else if ids.count == 1, before == 1, joined.isEmpty { (gone.joined(separator: " + "), tr("不再和\(list(members[0]))轮着做")) }
                else if ids.count == 1, before == 1, gone.isEmpty { (whole, tr("把\(list(joined))加进超级组")) }
                else { (whole, gone.isEmpty ? tr("组成超级组", "change") : tr("组成超级组，\(list(gone))不再轮着做")) }
            changes.append(Change(id: "superset." + part.map(String.init).joined(separator: "-"), title: title, detail: detail,
                                  entries: Dictionary(uniqueKeysWithValues: part.map { ($0, groups[$0] ?? "") }), idle: rest,
                                  isFormed: moved.contains { isTogether(groups[$0.0], groups[$0.1]) }))
        }
    }

    /// 这个动作的超级组另有一行
    func change(of entry: Int) -> Change? { changes.first { $0.entries[entry] != nil } }
}
