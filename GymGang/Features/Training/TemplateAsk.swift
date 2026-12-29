import Foundation
import Observation
import SwiftData
import UIKit

/// 练完后问一次要不要更新模板。训练这时已经存好，不管怎么答都不影响它。
/// 总结页点了「结束」就问；在手表、锁屏或用语音结束的，手机下次打开时问。每次训练最多问一次，没答就离开等于不改。
@MainActor @Observable
final class TemplateAsk {
    static let shared: TemplateAsk = {
        #if DEBUG
        if DemoData.isEnabled { return TemplateAsk(file: nil) }
        #endif
        return TemplateAsk(file: "template-update.json")
    }()

    /// 过了一天就不再问
    nonisolated static let limit: TimeInterval = 86400

    @MainActor struct Asking {
        let routine: Routine
        let diff: TemplateDiff
        /// 打了勾的几处
        var picked: Set<String>

        /// 照挑中的改完，模板里还有动作
        var isReady: Bool { !picked.isEmpty && !leavesNothing }
        var leavesNothing: Bool { diff.applying(picked).isEmpty }
    }
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        var text: String, canUndo = false
    }

    /// 练完了、还没问的
    private(set) var pending: TemplateFacts?
    private(set) var asking: Asking?
    /// 「模板已更新 3 处」
    private(set) var notice: Notice?
    @ObservationIgnored private var undoable: (() -> Bool)?
    /// 只在内存里时是空的
    @ObservationIgnored private let file: String?

    init(file: String?) {
        self.file = file
        pending = file.flatMap { AccountFiles.read(TemplateFacts.self, $0) }
    }

    /// 训练存好了
    func finished(_ facts: TemplateFacts) {
        pending = facts
        if let file { AccountFiles.write(facts, file) }
    }

    /// 开始了下一次训练
    func drop() { (asking, _) = (nil, take()) }

    /// 拿出来就从手机上删掉：这一页开着时退出 App，下次不再问
    private func take() -> TemplateFacts? {
        guard let facts = pending else { return nil }
        pending = nil
        if let file { AccountFiles.delete(file) }
        return facts
    }

    /// 和模板不一样就问，返回有没有问
    @discardableResult
    func ask(in context: ModelContext, now: Date = Date()) -> Bool {
        guard let facts = take(), now.timeIntervalSince(facts.endedAt) < Self.limit, !Self.isPast(facts, in: context),
              let routine = Self.routine(facts, in: context) else { return false }
        let diff = TemplateDiff(facts, routine, in: context)
        guard !diff.changes.isEmpty else { return false }
        (notice, undoable) = (nil, nil)
        asking = Asking(routine: routine, diff: diff, picked: Set(diff.changes.map(\.id)))
        return true
    }

    private static func routine(_ facts: TemplateFacts, in context: ModelContext) -> Routine? {
        let id = facts.routineID
        return try? context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first
    }

    /// 那次训练已经删掉了，或者后面又练过了。从「健康」读来的不是用 App 练的，不算
    private static func isPast(_ facts: TemplateFacts, in context: ModelContext) -> Bool {
        let id = facts.workoutID, start = facts.startedAt
        let isKept = (try? context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id }))) == 1
        let later = try? context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.id != id && $0.startedAt > start && $0.source != "health" }))
        return !isKept || later != 0
    }

    // MARK: 回答

    func toggle(_ id: String) {
        guard let picked = asking?.picked else { return }
        if picked.contains(id) { asking?.picked.remove(id) } else { asking?.picked.insert(id) }
    }

    /// 「这次不改」、划掉
    func decline() { asking = nil }

    func update(in context: ModelContext) {
        guard let asking, asking.isReady else { return }
        self.asking = nil
        let routine = asking.routine
        guard routine.isAvailable else { return }
        // 问的时候模板可能又在别处改过，重新比一遍，只写还对得上的
        let diff = TemplateDiff(asking.diff.facts, routine, in: context), ids = asking.picked.intersection(diff.changes.map(\.id)), rows = diff.applying(ids)
        guard !ids.isEmpty, !rows.isEmpty else { return show(tr("模板在别处改过了，这次没有更新")) }
        let old = diff.rows, name = routine.name
        RoutineService.rewrite(routine, name: name, rows.map { ($0.item, $0.exercise, $0.plan) }, in: context)
        let saved = routine.sortedItems.map(\.planned)
        undoable = {
            // 更新以后又手动改过的，不能一撤销就没了
            guard routine.isAvailable, routine.sortedItems.map(\.planned).isSame(as: saved) else { return false }
            RoutineService.rewrite(routine, name: routine.name, old.map { ($0.item, $0.exercise, $0.plan) }, in: context)
            return true
        }
        show(tr("模板已更新 \(ids.count) 处"), canUndo: true)
    }

    // MARK: 更新以后

    private func show(_ text: String, canUndo: Bool = false) {
        notice = Notice(text: text, canUndo: canUndo)
        // 旁白等页面换完再念，不然会被盖掉
        Task {
            try? await Task.sleep(for: .seconds(1))
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    func undo() {
        guard let undoable else { return }
        self.undoable = nil
        show(undoable() ? tr("模板改回去了") : tr("模板后来又改过，没有撤销"))
    }

    func hideNotice(_ id: UUID) {
        guard notice?.id == id else { return }
        (notice, undoable) = (nil, nil)
    }

    // MARK: 用说的

    static var examples: [String] { [tr("更新", "spoken"), tr("不改", "spoken")] }

    /// 听懂了是更新还是不改；没听懂返回 nil
    nonisolated static func understand(_ text: String) -> Bool? {
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        // l10n: 以下是要听懂的说法，不是界面文字
        if says(#"^\s*(嗯|那|就)?[，,\s]*(不|别|先不|这次不|这次先不|不要|不用|先别)(改|更新|换|动|用|要|了)?(模板|模版|它)?(了|吧)?[。.!！]?\s*$|^\s*(算了|保持原样|和原来一样|还是原来的)(吧)?[。.!！]?\s*$|^\s*(no|nope|no,? thanks|skip( it)?|cancel|not (now|this time)|(leave|keep) (it|the template)( as it is| as is| alone)?|(don'?t|do not)( update| change)?( it| the template)?)[.!]?\s*$"#) { return false }   // l10n: 要听懂的说法
        if says(#"^\s*(嗯|好|好的|对)?[，,\s]*(请|帮我|就)?(全部|全都|都)?(更新|改|嗯|好|好的|对|是|是的|可以|行|要|确定|确认)(模板|模版|一下|它)?(吧|了|啊|的)?[。.!！]?\s*$|^\s*(yes|yeah|yep|ok|okay|sure|do it|go ahead)?[，,\s]*(please )?(update|change)?( it| all| the template| template)?( please)?[.!]?\s*$"#),   // l10n: 要听懂的说法
           text.contains(where: \.isLetter) { return true }
        return nil
    }
}
