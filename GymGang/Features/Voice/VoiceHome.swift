import Foundation
import SwiftData

/// 没在训练时说一句话能做的事
enum HomeCommand {
    case start(StartRequest)
    case open(AppTab, ProfileRoute? = nil)
    case answer(VoiceLogger.Note)
}

/// 听懂没在训练时说的话：开始哪个训练、以前练多重、打开哪一页
@MainActor
enum VoiceHome {
    // l10n: 以下是要听懂的说法，不是界面文字
    private enum Say {
        static let free = #"自由训练|随便练|空白训练|\b(free|empty|blank|quick) workout\b"#
        static let start = #"开始|开练|来练|练|做|来|\bstart\b|\bbegin\b|\blet'?s\b|\bdo\b"#
        static let workout = #"训练|锻炼|今天的|开始吧|开练|\bworkout\b|\btraining\b"#
        static let next = #"(今天|明天|下次|下一次|接下来).*(练什么|练啥|什么)|\bwhat('?s| is| do).*(today|next|train)"#
        static let ask = #"上次|上回|最好|最多|最重|纪录|多少|多重|\blast\b|\bbest\b|\brecord\b|\bpr\b|\bmax\b"#
        static let best = #"最好|最多|最高|最重|最大|纪录|\bbest\b|\bmax\b|\brecord\b|\bpr\b"#
        static let tabs: [(String, AppTab, ProfileRoute?)] = [
            (#"朋友圈|广场|\bmoments\b|\bplaza\b|\bfeed\b"#, .moments, nil), (#"朋友|好友|\bfriends?\b"#, .friends, nil), (#"动作库|\bexercises?\b|\blibrary\b"#, .library, nil),
            (#"记录|历史|日历|\bhistory\b|\blog\b|\bcalendar\b"#, .profile, .history), (#"我的模[板版]"#, .training, nil), (#"我的|设置|\bprofile\b|\bsettings\b"#, .profile, nil),
            (#"今天|训练|模[板版]|计划|\btoday\b|\btraining\b|\broutines?\b|\btemplates?\b|\bplans?\b"#, .training, nil),
        ]
        static let later = #"以后|今后|往后|每周|每个?星期|长期|\b(from now on|for good|every week|going forward)\b"#
        static let open = #"^\s*(打开|看看|看一下|看|去|回到)|\b(open|show|go to)\b"#
    }

    /// 说的是以后的安排
    static func isAboutLater(_ text: String) -> Bool { text.range(of: Say.later, options: [.regularExpression, .caseInsensitive]) != nil }

    static func understand(_ text: String, _ interpreter: VoiceInterpreter) -> HomeCommand? {
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        guard let context = interpreter.library.first?.modelContext else { return nil }
        let day = ProgramService.active(in: context)?.nextDay
        if says(Say.next) { return .answer(day.map(note) ?? .init(exercise: "", detail: tr("还没有计划，可以说「自由训练」"))) }
        let named = interpreter.mention(in: text)?.exercise
        if says(Say.ask), let named { return .answer(VoiceActionRunner.history(named, best: says(Say.best))) }
        if says(Say.open), let page = Say.tabs.first(where: { says($0.0) }) { return .open(page.1, page.2) }
        if says(Say.free) { return .start(.free) }
        // 光说「推日」也算；动作名里可能碰巧有模板名，所以先比名字
        let spoken = ExerciseNames.key(text)
        func isSaid(_ name: String) -> Bool { [name, trName(name)].map(ExerciseNames.key).contains { $0.count > 1 && spoken.contains($0) } }
        let days = ProgramService.active(in: context)?.sortedDays.filter { $0.status == .pending } ?? []
        if let day = days.first(where: { isSaid($0.title) }) { return .start(.day(day)) }
        let routines = (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))) ?? []
        if let routine = routines.filter({ isSaid($0.name) && !$0.sortedItems.isEmpty }).max(by: { $0.name.count < $1.name.count }) { return .start(.routine(routine)) }
        guard says(Say.start) else { return nil }
        if let named { return .start(.planned(trKey("自由训练"), [PlannedExercise(default: named)])) }
        guard says(Say.workout) else { return nil }
        return .start(day.map { .day($0) } ?? .free)
    }

    private static func note(_ day: ProgramDay) -> VoiceLogger.Note {
        let isToday = day.date <= Calendar.training.startOfDay(for: Date())
        return .init(exercise: "", detail: isToday ? tr("今天是\(day.displayTitle)，\(day.items.count) 个动作") : tr("下次是\(day.date.relativePlanText)，\(day.displayTitle)"))
    }

    /// 提示可以说什么，点一下也行
    static func examples(in context: ModelContext) -> [String] {
        let day = ProgramService.active(in: context)?.nextDay
        return [day.map { tr("开始\($0.displayTitle)") } ?? tr("自由训练"), tr("上次卧推多少"), tr("打开朋友圈")]
    }
}
