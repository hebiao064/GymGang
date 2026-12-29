import Foundation
import SwiftData

/// 没在训练时说一句话能做的事
enum HomeCommand {
    case start(StartRequest)
    case open(AppTab, ProfileRoute? = nil)
    case answer(VoiceLogger.Note)
}

/// 听懂没在训练时说的话：开始哪个训练、以前练多重、打开哪一页。名字怎么对在 HomeMenu 里
@MainActor
enum VoiceHome {
    // l10n: 以下是要听懂的说法，不是界面文字
    enum Say {
        static let free = #"自由训练|随便练|空白训练|\b(free|empty|blank|quick) workout\b"#
        static let start = #"开始|开启|启动|开练|来练|练|做|来|\bstart\b|\bbegin\b|\blet'?s\b|\bdo\b"#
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
        /// 「去练背」就是要练，「打开练背日」「看看练背日」要问一下
        static let look = #"^\s*(打开|看)|\b(open|show)\b"#
        /// 在说别的，不是现在要练
        static let other = #"没|不|别|昨天|前天|明天|后天|昨晚|刚才|刚练|刚做|疼|痛|酸|累|受伤|拉伤|练完|练过|做过|怎么|为什么|(?<!那)什么|多久|几天|几次|哪[天个里些]|谁|\b(not|don'?t|didn'?t|can'?t|never|yesterday|tomorrow|hurts?|hurting|sore|pain|painful|injured|tired|how|why|when|what|who|did|was|were|done|finished|weather)\b"#
        static let notThat = #"^\s*(不是|不对|错了|不|no|nope|not that)[，,。.、！!\s]*"#
    }
    /// 「第二个」
    static let ordinals = [#"第[一1]个?|头一个|\bfirst\b|^\s*(一|1|one)\s*$"#, #"第[二2两]个?|\bsecond\b|^\s*(二|2|two)\s*$"#, #"第[三3]个?|最后一个|\b(third|last)\b|^\s*(三|3|three)\s*$"#]   // l10n: 要听懂的说法

    static func says(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// 说的是以后的安排
    static func isAboutLater(_ text: String) -> Bool { says(Say.later, text) }

    /// 有把握的才返回
    static func understand(_ text: String, _ interpreter: VoiceInterpreter) -> HomeCommand? {
        if case .sure(let command)? = HomeMenu(interpreter)?.read(text) { command } else { nil }
    }

    /// 能打开的页面，名字给模型和按钮用
    static var pages: [(name: String, tab: AppTab, route: ProfileRoute?)] {
        [(tr("朋友圈"), .moments, nil), (tr("朋友"), .friends, nil), (tr("动作库"), .library, nil), (tr("记录"), .profile, .history), (tr("我的"), .profile, nil), (tr("训练", "tab"), .training, nil)]
    }

    static func page(_ text: String) -> (String, AppTab, ProfileRoute?)? {
        // 「打开朋友全」：字听错了，音还对得上。三个字都对得上才比「朋友」优先
        let words = ExerciseNames.words(text)
        func sounds(like length: (Int) -> Bool) -> (String, AppTab, ProfileRoute?)? {
            pages.first { page in
                let name = ExerciseNames.words(page.name)
                return length(name.count) && words.count >= name.count && HomeMenu.compare(words.suffix(name.count), name) != nil
            }.map { ($0.name, $0.tab, $0.route) }
        }
        return sounds { $0 > 2 } ?? Say.tabs.first { says($0.0, text) } ?? sounds { $0 == 2 }
    }

    /// 回答「今天练什么」
    static func next(_ today: HomeChoice) -> VoiceLogger.Note {
        guard case .start(.day(let day)) = today.command else { return .init(exercise: "", detail: tr("还没有计划，可以说「自由训练」")) }
        let isToday = day.date <= Calendar.training.startOfDay(for: Date())
        return .init(exercise: "", detail: isToday ? tr("今天是\(day.displayTitle)，\(day.items.count) 个动作") : tr("下次是\(day.date.relativePlanText)，\(day.displayTitle)"))
    }

    /// 提示可以说什么，点一下也行
    static func examples(in context: ModelContext) -> [String] {
        let day = ProgramService.active(in: context)?.nextDay?.displayTitle
        let routine = day == nil ? (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)])))?.first { !$0.sortedItems.isEmpty }?.displayName : nil
        return [(day ?? routine).map { tr("开始\($0)") } ?? tr("自由训练"), tr("上次卧推多少"), tr("打开朋友圈"), tr("新建练腿模板")]
    }
}
