import Foundation
import SwiftData

/// 大模型的回答：只说想做什么、提到了哪个动作。数字不归它管，仍由规则从原话里读，免得编造。
struct VoiceIntent: Equatable {
    enum Kind: String, CaseIterable { case logSets, addExercise, replaceExercise, removeExercise, addSets, setRest, extendRest, skipRest, undo, finishWorkout, askHistory, unknown }
    var kind: Kind
    var exercise = ""
    var newExercise = ""
}

/// 不用云端模型时，把一句话变成 VoiceAction。常用说法靠规则，马上有结果，没有网络也行；规则不认识的交给手机自带的模型分类，再在这里核对。
@MainActor
struct VoiceInterpreter {
    /// 没在训练时为空，只能问以前的成绩
    let workout: Workout?
    /// 可以加进训练的全部动作
    let library: [Exercise]
    /// 没说动作名时指的是哪个
    let current: WorkoutEntry?
    /// Siri 的「用 GymGang 记一组」说的就是要记，不用再说做完
    var logsRightAway = false
    /// 刚按说的填好、还没做的那组。接着说「不对，应该是 75」改的是它
    var justFilled: SetEntry?

    init(workout: Workout?, current: WorkoutEntry?, context: ModelContext) {
        self.workout = workout
        self.current = current
        library = ((try? context.fetch(FetchDescriptor<Exercise>())) ?? []).filter { !$0.isHidden && !$0.isArchived }
    }

    // l10n: 以下是要听懂的说法，不是界面文字
    private enum Say {
        static let add = #"(^|[，,。；;])\s*((再|帮我|给我|我想|我要|想|要|请|然后)\s*)*(加上(?!斜)|加入|添加|新增|安排|加|接下来(我)?(想|要)?(做|练)?|下一个(动作)?(做|练|是)?|开始(做|练)|can you add|please add|add|throw in|next up is|next up|next is|let'?s do|let me do|start doing|put in|我?(还)?(想|要)(再)?(做|练)|can we do|i want to do|i wanna do)\s*(一个|个|一下|an?\b|some\b|the\b)?\s*(新)?(的)?(动作|练习|项目|new exercise|exercise|movement)?\s*[，,：:。.]*\s*"#
        static let addSets = #"((再|多)?[加添补]|多做)(?!了)\s*(\S{1,3}?)\s*组|(\S+\s+more|another)\s+sets?\s+(of|on|for)\b|\S+\s+extra\s+sets?\b|\badd\s+(\S+)\s+(more\s+)?sets?\b"#
        /// 「做了两组」是做完的
        static let past = #"了|\b(did|done|finished|got|completed)\b"#
        static let tired = #"等|累|喘|缓|没好|\btired\b|\bwait\b|\bhold on\b|\blonger\b|\bmore\b|\bnot ready\b"#
        static let thisExercise = #"动作|这个|\bexercise\b|\bthis\b"#
        /// 「休息加到三分钟」说的是以后每次休多久
        static let restUpTo = #"休息.*(到|成|为)|\brest\b.*\bto\b"#
        static let another = #"来|再|\banother\b|\bsome\b|\bmore\b"#
        static let more = #"再|多|另外|延长|\banother\b|\bmore\b|\bextra\b|\blonger\b"#
        static let everyRest = #"每|组间|改|调|设|\bset\b|\bevery\b|\beach\b|\bbetween\b|\brests?\b"#
        static let addWord = #"加|添|多|再|\badd\b|\bmore\b|\bextra\b|\banother\b"#
        static let start = #"开始|继续|下一组|\bstart\b|\bnext\b|\bgo\b"#
        static let lastTime = #"上次|上回|上周|\blast (time|week)\b"#
        static let now = #"接下来|下一个|开始|现在|\bnext\b|\bstart\b|\bnow\b|let'?s do|let me do"#
        static let question = #"最多|多少|多重|几公斤|什么|吗[？?。]?\s*$|最好|最高|最重|纪录|\bwhat\b|\bhow\b|\bbest\b|\brecord\b"#
        static let best = #"最好|最多|最高|最重|最大|纪录|\bbest\b|\bmax\b|\brecord\b|\bpr\b"#
        static let rest = #"休息|歇|\brest\b"#
        static let correct = #"其实|应该是|说错|记错|不对|搞错|改成|更正|\bactually\b|\bi meant\b|\bcorrection\b|\bshould be\b"#
        static let undo = #"^\s*(撤销|撤回|undo|undo that)[。.!！]?\s*$"#
        static let skip = #"^\s*(跳过休息|结束休息|skip rest|skip the rest)[。.!！]?\s*$"#
        static let finish = #"^\s*(我)?(要)?(结束|完成)(今天的|这次)?训练(了|吧)?[。.!！]?\s*$|\b(end|finish) (the |my |this )?workout\b"#
        /// 只说做完了，没说重量、次数，也没说训练：做完的是这一组，不是整次训练
        static let setDone = #"^\s*(好了?|ok|okay)?[，,\s]*((我|这|这一|最后一)?(组|组动作)?\s*(做完|完成|搞定|打卡)(了|啦)?|(done|finished|complete|completed)( with)?( (this|that|the last) set)?|(this |that |the last )?set (is )?(done|finished|complete|completed))\s*[。.!！]?\s*$"#
        static let done = #"做完|完成|搞定|打卡|\b(done|finished|completed?)\b"#
        static let again = #"再|一样|同样|相同|照旧|不变|\b(same|again|another|one more)\b"#
        /// 换到后面的动作，没说是哪个
        static let next = #"^\s*(好了?|ok|okay)?[，,\s]*(我?(要|想)?(换|去|到|做|练|开始|跳到|进入|来)?(下一个|下个|下一项)(动作|练习|项目)?|(go to |on to |move on to |skip to |start )?(the )?next (exercise|movement|one))(吧|了)?\s*[。.!！]?\s*$"#
        /// 说的只是一组或一个动作
        static let onlyPart = #"这个|动作|组|下一|\bsets?\b|\bexercise\b|\bnext\b"#
        static let whole = #"训练|今天|结束|收工|回家|不练|全部|都|\b(workout|today|training|everything|all|home|call it|session)\b"#
        static let time = #"秒|分钟|小时|\bminutes?\b|\bseconds?\b|\bhours?\b"#
        static let amountOfTime = #"([\d.]+|[一二两三四五六七八九十百半]+|\b(a|an|another|one|two|three|four|five|half an?)\b)\s*(more\s*)?个?半?\s*(秒钟?|分钟?|小时|会儿?|阵|minutes?|mins?|seconds?|secs?|hours?|bit|while)半?"#
        static let between = #"之间|组间|\bbetween\b"#
        static let change = #"换|删|去掉|不做|不练|不想|取消|\bswap\b|\breplace\b|\bremove\b|\bdelete\b|\bswitch\b|\bskip\b|\bcancel\b|\bscratch\b|\bundo\b"#
        /// 「换成 60 公斤，8 个」说的是重量
        static let newWeight = #"(换(成|到|了)?|switch(ed)? to)\s*([\d.]+|[一二两三四五六七八九十百]+)\s*(公斤|千克|斤|磅|kg|lbs?|pounds?|的|[，,\s]\s*\S)"#
        /// 说的是以后的安排。本机这套改不了长期计划，不能当成今天的成绩记下来
        static let plan = #"计划|以后|今后|每周|每个?星期|下周|长期|(周|星期|礼拜)[一二三四五六日天]|\b(from now on|for good|every week|next week|going forward|my plan|the plan|program)\b|\b(mon|tues|wednes|thurs|fri|satur|sun)days?\b|\b(push|pull|leg) day\b|[推拉腿]日"#
        static let yes = #"^\s*(嗯|对|好|好的|是|是的|可以|行|确认|确定|没错|没问题|改吧|就这样|yes|yeah|yep|ok|okay|sure|confirm|do it|go ahead)[，,。.!！\s]*(确认|改吧|好的|可以|please|do it|go ahead)?[。.!！]?\s*$"#
        static let no = #"^\s*(不|不用|不用了|不要|不改|不改了|不是|算了|取消|no|nope|never mind|cancel|don'?t)[，,。.!！\s]*(算了|不改了|取消|thanks)?[。.!！]?\s*$"#
        // 整句只说要加减一点、没说多少，就是一格。「80 公斤 8 个，比上次重一点」不算
        private static let bitBefore = #"^\s*((好|嗯|那|就|再|给我|帮我|把|重量|这组|这一组|下组|下一组|接下来|我|想|要)[，,\s]*)*"#, bitAfter = #"\s*一?(点|些|档|格)儿?(重量)?(吧|了)?[。.!！\s]*$"#
        private static let aBit = #"(a (little|bit|notch)( bit)?( more)?( weight)?|some( more)? weight)\s*[.!]?\s*$"#, please = #"^\s*((ok|okay|please|can you|let'?s)[,\s]+)*"#
        static let addBit = bitBefore + "(加上?|加重|升)" + bitAfter + "|" + please + #"(add|go up|up|bump (it|the weight) up|increase (it|the weight))( by)? "# + aBit   // l10n: 要听懂的说法
        static let dropBit = bitBefore + "(减掉?|减轻|降低?)" + bitAfter + "|" + please + #"(go down|down|drop( it| the weight)?|take off|reduce (it|the weight)|lower (it|the weight))( by)? "# + aBit   // l10n: 要听懂的说法
        static let heavier = bitBefore + "[重沉]" + bitAfter + "|" + please + #"(go |make it )?(a (little|bit) )?heavier\s*[.!]?\s*$"#   // l10n: 要听懂的说法
        static let lighter = bitBefore + "轻" + bitAfter + "|" + please + #"(go |make it )?(a (little|bit) )?lighter\s*[.!]?\s*$"#   // l10n: 要听懂的说法
        /// 「加一点，8 个」：前半句
        static let someMore = #"(加|加上|加了|加重|加重了)\s*一?(点|些)儿?(重量)?|\badd(ed)? (a (little|bit)( more)?( weight)?|some( more)? weight)\b"#
        static let someLess = #"(减|减了|减掉|减轻|减轻了)\s*一?(点|些)儿?(重量)?|\b(drop|dropped|took off|take off) (a (little|bit)( weight)?|some weight)\b"#
        /// 只说再来一组、跟刚才一样，没说别的
        static let sameAgain = #"^\s*(好了?|ok|okay)?[，,\s]*((再|又)(来|做)\s*(一|1)?\s*组(一样的)?|((跟|和|与)?\s*(刚才|刚刚|上一?组|上次)\s*(的|那组)?\s*)?(一样|相同|同样)(的)?(重量|次数)?|照旧|不变|(the )?same( again| thing| weight| (as )?(before|last time|the last one|last set))?|one more( set)?|another( set| one)?)(吧|了)?\s*[。.!！]?\s*$"#
        /// 明说的是已经做完的那组，不是刚填好的
        static let lastSet = #"上一?组|刚做|刚才(做|那组)|\b(last|previous) set\b"#
        /// 比刚才重多少、轻多少，不是整句的重量和次数
        static let compared = #"比|重(?!量)|轻|[加减多少]|更|\b(heavier|lighter|heavy|light|more|less|plus|minus|add|added|drop|dropped|up|down)\b"#
        static let aMinute = #"\b(another|a|one more|1 more)\s+minute\b"#
    }

    private func says(_ pattern: String, _ text: String) -> Range<String.Index>? { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) }

    // MARK: - 不用大模型也不会听错的

    /// 整句话就是一个命令，或者就是一组完整的成绩。这些不用等网络，也不花钱。
    func plain(_ text: String) -> VoiceAction? {
        if says(Say.undo, text) != nil { return .undo }
        if says(Say.skip, text) != nil { return .skipRest }
        if says(Say.finish, text) != nil { return .finishWorkout }
        if let action = move(text) ?? nudge(text) ?? retype(text) { return action }
        guard says(Say.plan, text) == nil, says(Say.change, text) == nil, says(Say.question, text) == nil, says(Say.correct, text) == nil, says(Say.add, text) == nil, says(Say.time, text) == nil,
              case .log(let result, let entry)? = log(text), !result.isUnsure, entry === current, result.sets.count == 1, SpokenSetParser.saysOnlyLoadAndReps(text) else { return oneSet(text) }
        return .log(result, entry)
    }

    /// 「35 磅 10 个，做完了」「准备做 10 个」「下一组 35 磅」「再来一组」：去掉这些说法，剩下的就是一组的重量和次数
    private func oneSet(_ text: String) -> VoiceAction? {
        // 「做完了，下一组 70 公斤」是两件事，不能并成一组
        guard !logsRightAway, SpokenDone.split(text) == nil, let entry = current, says(Say.plan, text) == nil, says(Say.question, text) == nil, says(Say.time, text) == nil else { return nil }
        if says(Say.sameAgain, text) != nil, case .log(let result, let found)? = log(text), found === entry { return .log(result, entry) }
        let isFixing = says(Say.correct, text) != nil
        guard says(Say.change, text) == nil, !isFixing || justFilled?.entry === entry && says(Say.lastSet, text) == nil else { return nil }
        let core = SpokenDone.core(isFixing ? text.replacingOccurrences(of: Say.correct, with: " ", options: [.regularExpression, .caseInsensitive]) : text)
        guard says(Say.add, core) == nil, says(Say.compared, core) == nil, SpokenSetParser.isOneSet(core, allowsBare: isFixing),
              case .log(let result, let found)? = log(core), found === entry, result.sets.count == 1, !result.isUnsure || result.guessesReps else { return nil }
        return .log(result, entry)
    }

    /// 「35 磅 10 个做完了，下一组 40 磅」：前一件记上，后一件只填好
    func doneThenNext(_ text: String) -> (done: VoiceAction, next: VoiceAction)? {
        guard !logsRightAway, let said = SpokenDone.split(text) else { return nil }
        let first = said.done.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        guard case .log? = move(first) ?? oneSet(first), let done = move(first) ?? oneSet(first), let next = oneSet(said.next) else { return nil }
        return (done, next)
    }

    /// 再来一组、跟刚才一样
    func saysAgain(_ text: String) -> Bool { says(Say.again, text) != nil }
    /// 说了要加。「深蹲 3 组 10 个」没说，是在定这几组怎么做
    func saysAdd(_ text: String) -> Bool { says(Say.add, text) != nil || says(Say.addWord, text) != nil }
    /// 要改的是刚填好的那组，不是上一组做完的
    func fixesFilled(_ text: String, _ entry: WorkoutEntry?) -> SetEntry? { justFilled.flatMap { (entry == nil || $0.entry === entry) && says(Say.lastSet, text) == nil ? $0 : nil } }

    /// 云端的回答里每件事是不是做完了，只看原话里说这件事的那一段。不是记成绩的都算 true，照做
    func areDone(_ commands: [CloudCommand], in text: String) -> [Bool] {
        let logs = commands.indices.filter { [.log, .correct, .add].contains(commands[$0].kind) }
        var result = commands.map { _ in true }
        guard !logsRightAway, !logs.isEmpty else { return result }
        let clauses = SpokenDone.clauses(text)
        var starts: [Int?] = [], from = 0
        for i in logs {
            let start = place(commands[i], in: clauses, from: from)
            starts.append(start)
            if let start { from = start + 1 }
        }
        let done = logs.count == 1 && starts[0] == nil ? [SpokenDone.says(text)] : SpokenDone.each(clauses, starts: starts)
        for (i, isDone) in zip(logs, done) { result[i] = isDone }
        return result
    }

    /// 这件事是从第几段开始说的：提到了那个动作，或者有一样的数
    private func place(_ command: CloudCommand, in clauses: [String], from: Int) -> Int? {
        let exercise = command.exercise.isEmpty ? nil : exerciseNamed(command.exercise)?.exercise
        let numbers = command.sets.flatMap { [$0.weight, $0.reps, $0.seconds, $0.meters] }.filter { $0 > 0 }
        func score(_ clause: String) -> Int {
            let named = exercise == nil ? nil : mentionBySound(in: clause)
            let isNamed = named != nil && (named?.exercise ?? named?.entry?.exercise) === exercise
            return (isNamed ? 2 : 0) + (SpokenSetParser.numbers(clause).contains(where: numbers.contains) ? 1 : 0)
        }
        let scores = clauses.indices.filter { $0 >= from }.map { (at: $0, score: score(clauses[$0])) }
        guard let top = scores.map(\.score).max(), top > 0 else { return numbers.isEmpty ? clauses.indices.first { $0 >= from && (SpokenDone.says(clauses[$0]) || saysAgain(clauses[$0])) } : nil }
        return scores.first { $0.score == top }?.at
    }

    /// 整句话就是「完成」或「下一个动作」
    private func move(_ text: String) -> VoiceAction? {
        guard workout != nil, current != nil else { return nil }
        return says(Say.next, text) != nil ? .next : says(Say.setDone, text) != nil ? log(text) : nil
    }

    /// 整句话就是「加一点」「轻一点」：改接下来要做的那组
    private func nudge(_ text: String) -> VoiceAction? {
        guard let entry = current, entry.mode.usesReps, let set = TrainingFlow.pending(entry) else { return nil }
        if says(Say.addBit, text) != nil { return .nudge(set, true) }
        if says(Say.dropBit, text) != nil { return .nudge(set, false) }
        // 辅助重量越大越轻松
        if says(Say.heavier, text) != nil { return .nudge(set, entry.mode != .assisted) }
        if says(Say.lighter, text) != nil { return .nudge(set, entry.mode == .assisted) }
        return nil
    }

    /// 「这组是热身」「前两组是热身」「加一组热身」；「热身做完了」是照填好的记上一组热身
    private func retype(_ text: String) -> VoiceAction? {
        guard let entry = current, says(Say.plan, text) == nil, says(Say.question, text) == nil else { return nil }
        if let added = SpokenKind.added(text) {
            guard !added.rest.isEmpty else { return .addWarmups(added.count, entry, nil) }
            // 「加一组热身 40 公斤 10 个」：没说到的留 0，和点按钮一样推算，不抄正式组的
            guard !SpokenDone.says(text), SpokenSetParser.isOneSet(added.rest), let result = SpokenSetParser.parse(added.rest, in: SpokenSetWriter.context(for: entry)), result.sets.count == 1, let set = result.sets.first else { return nil }
            return .addWarmups(added.count, entry, SetValues(weightKg: SpokenSetParser.saysOnlyReps(added.rest) ? 0 : set.weightKg, reps: result.guessesReps ? 0 : set.reps))
        }
        if SpokenDone.says(text) {
            if SpokenKind.read(text)?.which != .last, SpokenKind.read(SpokenDone.core(text))?.which == .now, TrainingFlow.pending(entry) != nil { return log(text) }
        }
        guard let said = SpokenKind.read(text) else { return nil }
        let all = entry.sortedSets, sets: [SetEntry]
        switch said.which {
        case .now: sets = [TrainingFlow.pending(entry) ?? all.last].compactMap { $0 }
        // 做完最后一组会换到下一个动作，说的还是刚才那组
        case .last: sets = [lastDone(nil)].compactMap { $0 }
        case .numbers(let numbers):
            // 「第二组」数的是正式组。「第二组不是热身」说的是热身第二组
            let work = all.filter { $0.kind != .warmup }, warmups = all.filter { $0.kind == .warmup }
            let found = numbers.map { n in said.kind == .normal && n <= warmups.count && (n > work.count || work[n - 1].kind == .normal) ? warmups[n - 1] : n <= work.count ? work[n - 1] : nil }
            sets = found.contains { $0 == nil } ? [] : found.compactMap { $0 }
        }
        return sets.isEmpty ? nil : .setKind(said.kind, sets)
    }

    /// 「加一点，8 个」写成「加 10 lb，8 个」，一点就是这个动作的一格。只说了次数才换，已经说了多重的不动
    func spelledOut(_ text: String) -> String {
        let up = says(Say.someMore, text)
        guard let phrase = up ?? says(Say.someLess, text), let entry = mention(in: text)?.entry ?? current, let exercise = entry.exercise, entry.mode.usesReps, SpokenSetParser.saysOnlyReps(text.replacingCharacters(in: phrase, with: " ")) else { return text }
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        return text.replacingCharacters(in: phrase, with: "\(up == nil ? "减" : "加") \(PlateRack.text(exercise.step(unit))) \(unit == .jin ? "斤" : unit.rawValue) ")   // l10n: 要听懂的说法
    }

    /// 模型说要结束整次训练时再看一眼原话：只说了一组或一个动作做完，就不结束
    func finishing(_ text: String) -> VoiceAction {
        move(text) ?? (says(Say.onlyPart, text) != nil && says(Say.whole, text) == nil ? .next : .finishWorkout)
    }

    /// 回答「要不要这样改」；说的是别的就返回 nil
    func answer(_ text: String) -> Bool? { says(Say.yes, text) != nil ? true : says(Say.no, text) != nil ? false : nil }

    /// 想改以后的安排
    func saysPlan(_ text: String) -> Bool { says(Say.plan, text) != nil }

    // MARK: - 规则

    func rules(_ text: String) -> VoiceAction? {
        if says(Say.undo, text) != nil { return .undo }
        if says(Say.skip, text) != nil { return .skipRest }
        if says(Say.finish, text) != nil { return .finishWorkout }
        if let action = move(text) ?? nudge(text) ?? retype(text) { return action }
        // 「上次卧推多重」里没有要记的东西
        if says(Say.question, text) != nil {
            guard says(Say.best, text) != nil || says(Say.lastTime, text) != nil, let named = mentionBySound(in: text), let exercise = named.exercise ?? named.entry?.exercise else { return nil }
            return .history(exercise, best: says(Say.best, text) != nil)
        }
        if says(Say.change, text) != nil, says(Say.newWeight, text) == nil { return nil }
        if let action = add(text) ?? moreSets(text) ?? addSimilar(text) { return action }
        // 说了要加、要做，却没听懂是什么动作，不能当成做完了一组
        if says(Say.addSets, text) != nil, says(Say.past, text) == nil, !SpokenSetParser.saysLoadOrReps(text) { return nil }
        if let verb = addVerb(text), says(Say.now, String(text[verb])) != nil || SpokenSetParser.hasUnknownWords(String(text[verb.upperBound...])) { return nil }
        return log(text)
    }

    /// 加深蹲、加一个动作，高位下拉，4 组 12 个
    private func add(_ text: String) -> VoiceAction? {
        guard let rest = afterVerb(text), let named = mentionBySound(in: rest) else { return nil }
        switch named.what {
        case .exercise(let exercise): return .add(exercise, plan: plan(named.rest, for: exercise), startsNow: says(Say.now, text) != nil, isGuess: named.isLoose)
        // 已经在训练里：「加两组卧推」是加组，「加卧推」没什么可做的
        case .entry: return nil
        }
    }

    /// 「80 公斤 8 个，加……」前半句是成绩，不算
    private func addVerb(_ text: String) -> Range<String.Index>? { says(Say.add, text).flatMap { SpokenSetParser.hasNumber(String(text[..<$0.lowerBound])) ? nil : $0 } }
    private func afterVerb(_ text: String) -> String? { addVerb(text).map { String(text[$0.upperBound...]) } }

    /// 名字说得不全或不太一样：找最像的
    private func addSimilar(_ text: String) -> VoiceAction? {
        guard let rest = afterVerb(text), says(Say.rest, text) == nil, says(Say.time, text) == nil, SpokenSetParser.hasUnknownWords(rest) else { return nil }
        let name = String(rest.prefix { !$0.isNumber && !"，,。.一二两三四五六七八九十".contains($0) })   // l10n: 要听懂的说法
        guard let found = exerciseNamed(name), !isInWorkout(found.exercise) else { return nil }
        return .add(found.exercise, plan: plan(String(rest.dropFirst(name.count)), for: found.exercise), startsNow: says(Say.now, text) != nil, isGuess: true)
    }

    private func isInWorkout(_ exercise: Exercise) -> Bool { entries.contains { $0.exercise === exercise } }

    private func moreSets(_ text: String) -> VoiceAction? {
        guard let phrase = says(Say.addSets, text), says(Say.past, text) == nil else { return nil }
        let named = mentionBySound(in: text, library: false)
        guard let entry = named?.entry ?? current, named?.exercise == nil, let count = setCount(String(text[phrase])) else { return nil }
        // 「加 5 公斤做两组」说的是成绩
        guard !SpokenSetParser.saysLoadOrReps(text) else { return nil }
        // 提到了别的词，可能是没认出来的动作
        if named == nil, SpokenSetParser.hasUnknownWords(text.replacingCharacters(in: phrase, with: " ")) { return nil }
        return .addSets(count, entry)
    }

    private func log(_ text: String) -> VoiceAction? {
        let text = spelledOut(text)
        // 读音只是相近的，只认训练里已经有的动作：听岔了也不能凭空加一个动作、记上一组
        var named = mentionBySound(in: text, library: false)
        // 「肩推」是简称，训练里的「坐姿哑铃推举」也算
        if let name = named, name.exercise != nil, !name.isFull, let entry = entries.first(where: { $0.spokenNames.contains { $0.contains(name.said) } }) {
            (named!.what, named!.isLoose) = (.entry(entry), true)
        }
        if case .exercise(let exercise)? = named?.what {
            // 「再来个腿弯举」没说成绩，是想加上
            if !SpokenSetParser.hasNumber(named!.rest) { return says(Say.another, text) == nil ? nil : .add(exercise, plan: [], startsNow: false, isGuess: true) }
            guard !saysOnlyTime(text, exercise.mode), let result = SpokenSetParser.parse(named!.rest, in: Self.context(for: exercise)) else { return nil }
            return .logNew(result, exercise)
        }
        guard let entry = named?.entry ?? current, !saysOnlyTime(text, entry.mode) else { return nil }
        var context = SpokenSetWriter.context(for: entry)
        let rest = named?.rest ?? text
        // 没有要做的组了还说「做完了」，不是又做了一组，也不是要结束训练
        if TrainingFlow.pending(entry) == nil, says(Say.done, rest) != nil, says(Say.again, rest) == nil, !SpokenSetParser.hasNumber(rest) { return .next }
        // 「上一组其实只做了 6 个」是改刚才那组，不是又做了一组
        if says(Say.correct, text) != nil, let set = fixesFilled(text, named?.entry) {
            context = SpokenSetWriter.context(for: set.entry ?? entry)
        } else if says(Say.correct, text) != nil, let set = lastDone(named?.entry) {
            context = SpokenSetWriter.context(for: set.entry ?? entry)
            (context.planned, context.last) = (set.values, set.values)
            guard let result = SpokenSetParser.parse(rest, in: context), result.sets.count == 1, var values = result.sets.first else { return nil }
            values.kind = result.kind ?? set.kind
            values.incline = set.incline
            if values.rpe == 0 { values.rpe = set.rpe }
            return .correct(values, set)
        }
        guard var result = SpokenSetParser.parse(rest, in: context), result.sets.allSatisfy({ $0.weightKg >= 0 && $0.reps <= 500 }) else { return nil }   // 「50 12个」会连成 5012
        // 光一个「一」多半是别的意思，例如 that last one
        if entry.mode.usesReps, result.sets.count == 1, result.sets[0].reps == 1, !SpokenSetParser.saysWork(rest) { return nil }
        // 可能说的是别的动作，再让大模型看一眼
        if named?.isLoose == true || SpokenSetParser.hasUnknownWords(rest) { result.isUnsure = true }
        return .log(result, entry)
    }

    /// 「再给我一分钟」「休息改成 90 秒」说的不是成绩
    private func saysOnlyTime(_ text: String, _ mode: TrackingMode) -> Bool {
        let isRest = says(Say.rest, text) != nil
        // 计时动作里「休息两分钟」不能当成做了两分钟
        guard mode.usesReps else { return isRest }
        guard isRest || says(Say.time, text) != nil else { return false }
        if isRest, says(Say.between, text) != nil { return true }
        return !SpokenSetParser.saysWork(text.replacingOccurrences(of: Say.amountOfTime, with: " ", options: [.regularExpression, .caseInsensitive]))
    }

    func lastDone(_ entry: WorkoutEntry?) -> SetEntry? {
        (entry?.sortedSets ?? workout?.completedSets ?? []).filter { $0.isCompleted && $0.completedAt != nil }.max { ($0.completedAt!, $0.order) < ($1.completedAt!, $1.order) }
    }

    // MARK: - 核对大模型的回答

    /// 规则听到了成绩，但动作不在训练里，或者有不认识的词：可能是想安排，不是做完了
    func wantsSecondOpinion(_ action: VoiceAction, _ text: String) -> Bool {
        switch action {
        case .logNew: true
        case .log(let result, _): result.isUnsure && SpokenSetParser.hasUnknownWords(text)
        default: false
        }
    }

    /// 规则已经听到成绩时，大模型只能改成这几种，免得好好的一组被当成别的
    func secondOpinion(_ intent: VoiceIntent, _ text: String) -> VoiceAction? {
        guard !SpokenSetParser.saysLoadOrReps(text) || [.addExercise, .addSets, .replaceExercise].contains(intent.kind) else { return nil }
        return check(intent, text)
    }

    func check(_ intent: VoiceIntent, _ text: String) -> VoiceAction? {
        // 名字必须是原话里有的，模型偶尔会编一个
        let spoken = ExerciseNames.key(text)
        func heard(_ name: String) -> String? { name.isEmpty || !spoken.contains(ExerciseNames.key(name)) ? nil : name }
        var name = heard(intent.exercise), newName = heard(intent.newExercise)
        // 模型有时会翻译或编造名字，这时直接从原话里找
        let isMadeUp = !intent.exercise.isEmpty && name == nil || !intent.newExercise.isEmpty && newName == nil
        if isMadeUp || (intent.kind == .replaceExercise && newName == nil) {
            let said = saidNames(in: text)
            if intent.kind == .replaceExercise { (name, newName) = (said.count > 1 ? said[0] : nil, said.last) } else { name = said.first ?? name }
        }
        /// 说了名字却不在训练里时不能乱猜成当前动作
        let entry = name.map { entryNamed($0) } ?? current
        switch intent.kind {
        case .logSets, .unknown:
            return nil
        case .addExercise:
            guard let name, let found = exerciseNamed(name), !isInWorkout(found.exercise) else { return nil }
            return .add(found.exercise, plan: plan(afterVerb(text) ?? text, for: found.exercise), startsNow: says(Say.now, text) != nil, isGuess: found.isGuess)
        case .replaceExercise:
            guard let newName, let found = exerciseNamed(newName) else { return nil }
            // 「用哑铃卧推代替杠铃卧推」，模型会把新旧填反
            if let name, name != newName, let entry = entries.first(where: { $0.exercise === found.exercise }), let other = exerciseNamed(name), !isInWorkout(other.exercise) { return .replace(entry, other.exercise) }
            // 模型有时把新动作填到两个空里
            guard let old = name == newName ? current : entry, old.exercise !== found.exercise else { return nil }
            return .replace(old, found.exercise)
        case .removeExercise:
            // 没说是哪个动作：「刚才多记了一组，去掉」要撤销的是那一组，不是整个动作
            if name == nil, says(Say.thisExercise, text) == nil { return .undo }
            return entry.map { .remove($0) }
        case .addSets:
            guard says(Say.addWord, text) != nil else { return says(Say.start, text) == nil ? nil : .skipRest }
            guard let entry, !SpokenSetParser.saysLoadOrReps(text) else { return nil }
            return .addSets(setCount(text) ?? 1, entry)
        case .setRest:
            guard let entry = entry ?? current, let seconds = seconds(text), (5...1800).contains(seconds) else { return nil }
            // 「再给我一分钟」只管这一次
            if says(Say.more, text) != nil, says(Say.everyRest, text) == nil { return .extendRest(seconds) }
            return .setRest(seconds, entry)
        case .extendRest where says(Say.restUpTo, text) != nil:
            return check(.init(kind: .setRest), text)
        case .extendRest, .skipRest:
            // 「再给我一分钟」「等等，我还累」不可能是跳过休息
            if intent.kind == .skipRest, says(Say.time, text) == nil, says(Say.tired, text) == nil { return .skipRest }
            return .extendRest(min(1800, max(5, seconds(text) ?? (says(Say.aMinute, text) == nil ? 30 : 60))))
        case .undo: return .undo
        case .finishWorkout: return finishing(text)
        case .askHistory:
            guard let exercise = name.flatMap({ entryNamed($0)?.exercise ?? exerciseNamed($0)?.exercise }) ?? (name == nil ? current?.exercise : nil) else { return nil }
            return .history(exercise, best: says(Say.best, text) != nil)
        }
    }

    /// 原话里依次提到的动作
    private func saidNames(in text: String) -> [String] {
        var text = text, found: [(String, Int)] = []
        while found.count < 3, let hit = mention(in: text) {
            guard let range = text.range(of: hit.said) else { break }
            found.append((hit.said, text.distance(from: text.startIndex, to: range.lowerBound)))
            // 占住位置，后面的先后顺序才对
            text.replaceSubrange(range, with: String(repeating: " ", count: hit.said.count))
        }
        return found.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func seconds(_ text: String) -> Int? {
        SpokenSetParser.parse(text, in: .init(mode: .duration))?.sets.first?.durationSeconds
    }

    private func setCount(_ text: String) -> Int? {
        SpokenSetParser.setCount(text).flatMap { (1...10).contains($0) ? $0 : nil }
    }

    private func plan(_ text: String, for exercise: Exercise) -> [SetValues] {
        guard var result = SpokenSetParser.parse(text, in: Self.context(for: exercise)) else { return [] }
        // 说了每组怎么做、没说几组，就和手动加一样多
        if result.sets.count == 1, SpokenSetParser.setCount(text) == nil { result.sets = Array(repeating: result.sets[0], count: defaultSets(exercise)) }
        return result.sets
    }
    /// 没说几组时。「加个跑步，20 分钟」说的是一次，不是三个 20 分钟
    func defaultSets(_ exercise: Exercise) -> Int { exercise.mode == .cardio ? 1 : workout.map { WorkoutService.defaultSets(for: exercise, in: $0) } ?? 3 }

    static func context(for exercise: Exercise) -> SpokenSetParser.Context {
        let last = WorkoutService.lastSets(exercise).first?.values
        return SpokenSetWriter.context(mode: exercise.mode, equipment: exercise.equipment, planned: last ?? SetValues(reps: exercise.mode.usesReps ? 10 : 0), last: nil)
    }

    // MARK: - 说的是哪个动作

    struct Mention {
        enum What {
            case entry(WorkoutEntry), exercise(Exercise)
            @MainActor var names: [String] {
                switch self {
                case .entry(let e): e.spokenNames
                case .exercise(let e): e.spokenNames
                }
            }
        }
        var what: What
        /// 去掉动作名之后的话，免得名字里的数字被当成成绩
        var rest: String
        /// 原话里的动作名
        var said = ""
        var isFull = true
        /// 器材对不上，不太确定
        var isLoose = false
        /// 只是读音相近
        var isNear = false
        var entry: WorkoutEntry? { if case .entry(let e) = what { e } else { nil } }
        var exercise: Exercise? { if case .exercise(let e) = what { e } else { nil } }
    }

    private var entries: [WorkoutEntry] { workout?.sortedEntries ?? [] }

    /// 先在训练里找，再到动作库里找。「上斜卧推」里也有「卧推」，所以取最长的；一样长时以训练里的为准。
    func mention(in text: String) -> Mention? {
        let words = ExerciseNames.words(text)
        var best: (what: Mention.What, hit: ExerciseNames.Hit)?
        for entry in [current].compactMap({ $0 }) + entries {
            if let hit = ExerciseNames.find(ExerciseNames.forms(of: entry.spokenNames), in: words), hit.length > best?.hit.length ?? 0 { best = (.entry(entry), hit) }
        }
        let found = library.compactMap { exercise in
            ExerciseNames.find(ExerciseNames.forms(of: exercise.spokenNames), in: words).flatMap { hit in hit.length > best?.hit.length ?? 0 ? (exercise, hit) : nil }
        }
        if let longest = found.map(\.1.length).max() {
            let top = found.filter { $0.1.length == longest }, full = top.filter(\.1.isFull)
            if let exercise = preferred((full.isEmpty ? top : full).map(\.0)) { best = (what(exercise), top.first { $0.0 === exercise }!.1) }
        }
        // 「腿弯举」不是「弯举」：名字的一部分比简称更长时，用更长的
        if let range = ExerciseNames.literalPart(of: text, longerThan: best?.hit.length ?? 0, extra: entries.map(\.exerciseName)) {
            let part = String(text[range]), hit = ExerciseNames.Hit(range: range, length: part.count, isFull: false)
            func has(_ names: [String]) -> Bool { names.contains { $0.contains(part) } }
            if let entry = entries.first(where: { has($0.spokenNames) }) { best = (.entry(entry), hit) }
            else if let exercise = preferred(library.filter { has($0.spokenNames) }) { best = (.exercise(exercise), hit) }
        }
        guard var best else { return nil }
        // 「哑铃弯举」不能当成杠铃弯举
        var isLoose = false
        if let gear = ExerciseNames.gear(before: best.hit.range, in: text) {
            let word = text[gear].trimmingCharacters(in: .whitespaces)
            func has(_ names: [String]) -> Bool { names.contains { $0.localizedCaseInsensitiveContains(word) } }
            if !has(best.what.names) {
                let range = gear.lowerBound..<best.hit.range.upperBound, said = String(text[range])
                func extra(_ names: [String]) -> Int? { has(names) ? names.compactMap { ExerciseNames.extra(said, in: $0) }.min().flatMap { $0 <= 2 ? $0 : nil } : nil }
                let near = library.compactMap { e in extra(e.spokenNames).map { (e, $0) } }, least = near.map(\.1).min()
                if let entry = entries.first(where: { extra($0.spokenNames) != nil }) { best.what = .entry(entry) }
                else if let exercise = preferred(near.filter { $0.1 == least }.map(\.0)) { best.what = .exercise(exercise) }
                else { isLoose = true }
                best.hit = .init(range: range, length: best.hit.length, isFull: false)
            }
        }
        return Mention(what: best.what, rest: text.replacingCharacters(in: best.hit.range, with: " "), said: String(text[best.hit.range]), isFull: best.hit.isFull, isLoose: isLoose)
    }

    /// 先照原样找；还剩听不懂的词时，再把常听混的音当成一样找一遍。放宽以后整句都说得通才算，听着一样近的有两个就不选
    func mentionBySound(in text: String, library allows: Bool = true) -> Mention? {
        let exact = mention(in: text)
        guard SpokenSetParser.hasUnknownWords(exact?.rest ?? text) else { return exact }
        let words = ExerciseNames.words(text), soft = words.map(\.soft)
        func hits<Item>(_ items: [Item], _ names: (Item) -> [String]) -> [(Item, ExerciseNames.Hit)] { items.compactMap { item in ExerciseNames.find(ExerciseNames.forms(of: names(item)), in: words, soft: soft).map { (item, $0) } } }
        let mine = hits(entries, \.spokenNames), others = hits(library, \.spokenNames)
        let longest = (mine.map(\.1.length) + others.map(\.1.length)).max() ?? 0
        guard longest > exact.map({ ExerciseNames.words($0.said).reduce(0) { $0 + ($1.text.first?.isASCII == true ? 2 : 1) } }) ?? 0 else { return exact }
        let top = others.filter { $0.1.length == longest }, own = mine.filter { $0.1.length == longest }
        guard allows || !own.isEmpty, let hit = own.first?.1 ?? top.first?.1, Set(own.map(\.1.key) + top.map(\.1.key)).count == 1 else { return exact }
        let rest = text.replacingCharacters(in: hit.range, with: " ")
        // 「上次声蹲多少」里剩下的是在问，不是没听懂
        guard !SpokenSetParser.hasUnknownWords(rest.replacingOccurrences(of: Say.question + "|" + Say.lastTime, with: " ", options: [.regularExpression, .caseInsensitive])) else { return exact }
        let full = top.filter(\.1.isFull)
        guard let what = own.first.map({ Mention.What.entry($0.0) }) ?? preferred((full.isEmpty ? top : full).map(\.0)).map(what) else { return exact }
        return Mention(what: what, rest: rest, said: String(text[hit.range]), isFull: hit.isFull, isLoose: true, isNear: true)
    }

    private func what(_ exercise: Exercise) -> Mention.What { entries.first { $0.exercise === exercise }.map { .entry($0) } ?? .exercise(exercise) }

    private func entryNamed(_ name: String) -> WorkoutEntry? {
        let named = mentionBySound(in: name)
        if let entry = named?.entry { return entry }
        // 说全了名字而训练里没有，就不是训练里名字相近的那个
        if named?.isFull == true { return nil }
        func extra(_ entry: WorkoutEntry) -> Int? { entry.spokenNames.compactMap { ExerciseNames.extra(name, in: $0) }.min() }
        return entries.compactMap { entry in extra(entry).map { (entry, $0) } }.min { $0.1 < $1.1 }?.0
    }

    /// 只说了一部分时找最接近的；isGuess 表示不太确定
    func exerciseNamed(_ name: String) -> (exercise: Exercise, isGuess: Bool)? {
        if let named = mentionBySound(in: name), let exercise = named.exercise ?? named.entry?.exercise { return (exercise, named.isNear) }
        let partial = library.compactMap { e in e.spokenNames.compactMap { ExerciseNames.extra(name, in: $0) }.min().map { (e, $0) } }
        if let least = partial.map(\.1).min(), let exercise = preferred(partial.filter { $0.1 == least }.map(\.0)) { return (exercise, least > 2) }
        let similar = library.map { e in (e, e.spokenNames.map { ExerciseNames.similarity(name, $0) }.max() ?? 0) }.filter { $0.1 >= 0.5 }
        guard let top = similar.map(\.1).max(), let exercise = preferred(similar.filter { $0.1 == top }.map(\.0)) else { return nil }
        return (exercise, true)
    }

    /// 动作库里常见的排在前面
    private static let order = Dictionary(uniqueKeysWithValues: ExerciseCatalog.items.enumerated().map { ($1.key, $0) })

    /// 在动作库里排第几，越小越常见
    func order(_ exercise: Exercise) -> Int { Self.order[exercise.seedKey] ?? 999 }

    /// 同样匹配时：最近练过的 > 收藏的 > 不用辅助的 > 杠铃、哑铃…… > 动作库里靠前的
    private func preferred(_ candidates: [Exercise]) -> Exercise? {
        guard candidates.count > 1 else { return candidates.first }
        func rank(_ e: Exercise) -> (Date, Int, Int, Int, Int) {
            (e.finishedEntries.first?.workout?.startedAt ?? .distantPast, e.isFavorite ? 1 : 0, e.mode == .assisted ? 0 : 1, -(Equipment.allCases.firstIndex(of: e.equipment) ?? 99), -(Self.order[e.seedKey] ?? 999))
        }
        return candidates.map { ($0, rank($0)) }.max { $0.1 < $1.1 }?.0
    }
}
