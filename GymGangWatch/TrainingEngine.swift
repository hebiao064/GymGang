import Foundation
import Observation
import UserNotifications
import WatchKit

/// 一次训练的流程：做到哪一组、休息、组内计时、结束。每次变化都存盘，异常退出后接着练。
@MainActor @Observable
final class TrainingEngine {
    struct Rest: Codable, Equatable {
        var start: Date
        var end: Date
    }
    /// 组内秒表，用于平板支撑和有氧
    struct Timing: Codable, Equatable {
        var set: String
        var start: Date
        /// 倒计时的秒数；0 为正计时
        var target: Int
        var end: Date? { target > 0 ? start.addingTimeInterval(TimeInterval(target)) : nil }
    }
    private struct Saved: Codable {
        var workout: WatchWorkout
        var target: WatchTarget?
        var rest: Rest?
        var timing: Timing?
        /// 以前没有这两项：没有 startedHere 的，看 workout.isFromPhone
        var startedHere: Bool?
        var removed: [String]?
    }

    /// isFromPhone 为真时手机上有同一场，改哪里都告诉手机；为假时还只在手表上
    private(set) var workout: WatchWorkout?
    /// 在手表上开始的。手机收下以后也还能在手表上放弃
    private(set) var startedHere = false
    /// 手机收下以前，在手表上减掉的组
    private var removed: [String] = []
    /// 上次手机说的休息和接下来做什么，变了才跟着改
    @ObservationIgnored private var heard: (rest: WatchRest?, next: String?) = (nil, nil)
    private(set) var target: WatchTarget?
    private(set) var rest: Rest?
    private(set) var timing: Timing?
    /// 正在改的、已经做完的一组。和手机一样直接改数值：勾还在，休息照走，接下来做哪一组也不变
    private(set) var fixing: String?
    /// 这次休息里刚组成的超级组，点错了可以马上拆开
    var justPaired: Bool {
        guard let paired, paired.rest == rest?.start, let entry = workout?.entry(paired.entry) else { return false }
        return entry.superset == paired.id && workout?.supersets.contains(paired.id) == true
    }
    /// entry 是刚加进来的那个，before 是组成以前接下来要做的
    private var paired: (id: String, entry: String, before: WatchTarget?, rest: Date)?
    /// 什么时候说的不轮着做了，这次休息就不再问
    private var declinedAt = Date.distantPast
    /// 正在看完成页
    var isFinishing = false
    /// 刚点了「结束并分享」的训练，在首页说一声谁来发
    struct Shared: Equatable {
        var id: UUID
        /// 已经交给 PhoneStore 去送
        var isSubmitted = false
    }
    private(set) var shared: Shared?
    /// 手机的训练在手机上结束了，回到首页时提示一次
    var phoneEnded = false

    @ObservationIgnored private let store: PhoneStore
    @ObservationIgnored private let health: HealthSession
    @ObservationIgnored private var alarm: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// 手机唤起了手表 App，但训练数据还没到：在这之前收到就自动打开
    @ObservationIgnored private var followUntil = Date.distantPast
    private static let file = "active.json", notificationID = "watch-timer"

    init(store: PhoneStore, health: HealthSession) {
        self.store = store
        self.health = health
        store.onLive = { [weak self] in self?.phoneChanged() }
        store.onConnect = { [weak self] in self?.offer() }
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        guard let saved = LocalFiles.load(Saved.self, from: Self.file) else { return }
        (workout, target, rest, timing) = (saved.workout, saved.target, saved.rest, saved.timing)
        (startedHere, removed) = (saved.startedHere ?? !saved.workout.isFromPhone, saved.removed ?? [])
        health.start(at: saved.workout.startedAt)
        startAlarm()
        // 退出期间手机上可能已经改过或结束
        if store.live != nil { phoneChanged() }
    }

    // MARK: - 当前位置

    var entry: WatchEntry? { workout?.entry(target?.entry) }
    var set: WatchSet? { target?.set.flatMap { workout?.set($0) } }

    // MARK: - 开始

    func start(_ plan: WatchPlan?) {
        begin(WatchWorkout(plan: plan, library: store.library))
    }

    /// 接着手机上的训练练。invited 表示由手机唤起，这时本地的手机训练可能是旧的，一分钟内收到新的会换过去。
    func followPhone(invited: Bool = false) {
        if invited { followUntil = Date().addingTimeInterval(60) }
        guard workout == nil, let phone = store.phoneWorkout else { return }
        begin(rebased(phone))
        // 练到一半才接过来的，从手机上接下来要做的那个开始
        guard let next = phoneTarget else { return }
        target = next
        save(now: true)
    }

    private func begin(_ new: WatchWorkout) {
        guard workout == nil else { return }
        phoneEnded = false
        shared = nil
        isFinishing = false
        workout = new
        (startedHere, removed) = (!new.isFromPhone, [])
        heard = new.isFromPhone ? (store.live?.rest, store.live?.next) : (nil, nil)
        target = new.next(after: nil)
        save(now: true)
        play(.start)
        health.start(at: new.startedAt)
    }

    /// 从后台回来：会话没起来就再试一次，过期的计时收尾
    func becameActive() {
        guard let workout else { return }
        health.start(at: workout.startedAt)
        startAlarm()
    }

    // MARK: - 记录

    func setValues(_ values: WatchValues, forSet id: String) {
        guard let changed = workout?.setValues(values, forSet: id, at: Date()), !changed.isEmpty else { return }
        submit(changed)
        save()
    }

    func complete(at date: Date = Date()) {
        guard let id = target?.set, let entry, let current = set, current.values.isFilled(entry.trackingMode) else { return play(.failure) }
        stopTiming()
        setDone(true, set: id, at: date)
        play(.success)
        target = workout?.next(after: entry.id) ?? WatchTarget(entry: entry.id, set: nil)
        startRest(after: id, at: date)
        // 跳过只有手表知道，手机会轮到跳过的那个
        if workout?.entries.contains(where: \.isSkipped) == true { tellNext() }
        save(now: true)
    }

    /// 打开做完的一组来改，为空就是改好了
    func fix(_ id: String?) {
        fixing = id.flatMap { workout?.set($0)?.isDone == true ? $0 : nil }
        save(now: true)
    }

    /// 这组其实没做：改回未完成并定位过去
    func reopen(_ id: String) {
        guard let entry = workout.flatMap({ w in w.entryIndex(ofSet: id).map { w.entries[$0] } }) else { return }
        stopRest()
        stopTiming()
        fixing = nil
        setDone(false, set: id, at: Date())
        target = WatchTarget(entry: entry.id, set: id)
        tellNext()
        save(now: true)
    }

    private func setDone(_ done: Bool, set id: String, at date: Date) {
        guard let changed = workout?.setDone(done, forSet: id, at: date) else { return }
        submit([changed], soon: true)
    }

    func select(entry id: String, set: String? = nil) {
        guard var w = workout, let i = w.entries.firstIndex(where: { $0.id == id }) else { return }
        w.entries[i].isSkipped = false
        workout = w
        stopTiming()
        fixing = nil
        let next = set ?? w.entries[i].sets.first { !$0.isDone }?.id
        target = WatchTarget(entry: id, set: next)
        tellNext()
        save(now: true)
    }

    func goNext() {
        guard let next = workout?.next(after: target?.entry) else { return }
        target = next
        tellNext()
        save(now: true)
    }

    func toggleSkip(_ id: String) {
        guard let i = workout?.entries.firstIndex(where: { $0.id == id }) else { return }
        if let timing, workout?.entryIndex(ofSet: timing.set) == i { stopTiming() }
        workout?.entries[i].isSkipped.toggle()
        if target?.entry == id || target?.set == nil {
            moveOn(from: id)
            tellNext()
        }
        save(now: true)
    }

    /// 手机上接下来也做这个
    private func tellNext() { if let workout, isLive, let target { store.submit(.choose(entry: target.entry), for: workout.id, soon: true) } }
    /// 手机上有同一场，而且认识所有的改法
    private var isLive: Bool { workout?.isFromPhone == true && store.canStart }

    func addSet(to id: String) {
        guard let w = workout, let i = w.entries.firstIndex(where: { $0.id == id }), let new = w.newSet(for: id) else { return }
        workout?.entries[i].sets.append(new)
        workout?.entries[i].isSkipped = false
        if w.isFromPhone { store.submit(.add(new, entry: id), for: w.id, soon: true) }
        if target?.set == nil { target = WatchTarget(entry: id, set: new.id) }
        save(now: true)
    }

    /// 至少留一组
    func removeSet(_ id: String) {
        guard let w = workout, let i = w.entryIndex(ofSet: id), w.entries[i].sets.count > 1 else { return }
        if timing?.set == id { stopTiming() }
        if fixing == id { fixing = nil }
        workout?.entries[i].sets.removeAll { $0.id == id }
        if w.isFromPhone { store.submit(.remove(set: id), for: w.id, soon: true) } else { removed.append(id) }
        if target?.set == id { moveOn(from: w.entries[i].id) }
        save(now: true)
    }

    /// 旧版手机收不到手表加的动作，跟着它练时不能加
    var canAddExercise: Bool { workout.map { !$0.isFromPhone || store.canStart } ?? false }
    func addExercise(_ exercise: WatchExercise) {
        guard canAddExercise, let id = workout?.add(exercise) else { return }
        if let workout, workout.isFromPhone, let entry = workout.entry(id) { store.submit(.addEntry(entry), for: workout.id, soon: true) }
        select(entry: id)
    }

    // MARK: - 超级组

    /// 旧版手机不认识手表组成的超级组：跟着它练时不问
    private var canGroup: Bool { workout.map { !$0.isFromPhone || store.live?.canGroup == true } ?? false }
    /// 休息页上问要不要一起轮着做的动作
    var partner: WatchEntry? { canGroup ? workout?.partner(declinedAt: declinedAt)?.partner : nil }
    /// 正在做的动作；另一个动作能和它轮着做时才有
    func current(pairingWith id: String) -> WatchEntry? {
        guard canGroup, let workout, let entry, let other = workout.entry(id), entry.id != id, entry.pending != nil, other.pending != nil, !other.isSkipped,
              !workout.mates(entry).contains(where: { $0.id == id }) else { return nil }
        return entry
    }

    /// 休息页：和换过来之前的那个轮着做，接下来就做它
    func pairWithPartner() {
        guard canGroup, let pair = workout?.partner(declinedAt: declinedAt) else { return }
        self.pair(pair.last, with: pair.partner.id, next: pair.partner.id)
    }
    /// 动作列表：现在这个不换，接着轮到它
    func pairWithCurrent(_ id: String) {
        guard let entry = current(pairingWith: id) else { return }
        pair(entry, with: id, next: entry.id)
    }

    /// entry 已经在轮的，再加进来一个
    private func pair(_ entry: WatchEntry, with other: String, next: String) {
        guard var w = workout else { return }
        let mates = Set(w.mates(entry).map(\.id) + [entry.id, other]), members = w.entries.filter { mates.contains($0.id) }, id = UUID().uuidString, before = target
        w.group(members.map(\.id), as: id)
        workout = w
        if target?.entry != next { target = WatchTarget(entry: next, set: w.entry(next)?.pending?.id) }
        paired = rest.map { (id, other, before, $0.start) }
        if w.isFromPhone { store.submit(.group(.init(id: id, members: members.map { .init(entry: $0.id, exercise: $0.key) }, next: next)), for: w.id, soon: true) }
        play(.click)
        save(now: true)
    }

    /// 和它轮着做的有几个，算上它自己；不能拆的为 0
    func supersetCount(_ id: String) -> Int { canGroup ? workout.flatMap { w in w.entry(id).map { w.mates($0).count } } ?? 0 : 0 }

    /// 不轮着做了。两个的整组拆开，三个以上的只移出这一个，还是接着做现在这组
    func leaveSuperset(_ id: String) {
        guard supersetCount(id) > 0, var w = workout, let superset = w.entry(id)?.superset else { return }
        w.leave(id) { store.library.exercise($0)?.rest }
        workout = w
        declinedAt = Date()
        if w.isFromPhone { store.submit(.leave(.init(id: superset, entry: id, next: target?.entry)), for: w.id, soon: true) }
        play(.click)
        save(now: true)
    }
    /// 休息页：刚组成就点了拆开，多半是点错了，接下来做什么也退回去
    func undoPairing() {
        guard justPaired, let paired else { return }
        if let before = paired.before, before.set.flatMap({ workout?.set($0) })?.isDone == false { target = before }
        leaveSuperset(paired.entry)
    }

    private func moveOn(from id: String) {
        target = workout?.next(after: id) ?? WatchTarget(entry: id, set: nil)
    }

    // MARK: - 休息

    private func startRest(after set: String, at date: Date) {
        guard store.library.autoRest, let seconds = workout?.restSeconds(afterSet: set) else { return stopRest() }
        let end = date.addingTimeInterval(TimeInterval(seconds))
        guard end > Date() else { return stopRest() }
        rest = Rest(start: date, end: end)
        startAlarm()
    }
    /// 手机上的休息也跟着变
    private func tellRest() { if let workout, isLive { store.submit(.rest(rest.map { WatchRest(start: $0.start, end: $0.end) }), for: workout.id, soon: true) } }

    func adjustRest(_ delta: TimeInterval) {
        guard var new = rest else { return }
        new.end = new.end.addingTimeInterval(delta)
        guard new.end > Date() else { return stopRest() }
        rest = new
        tellRest()
        startAlarm()
        save(now: true)
    }

    func stopRest() {
        guard rest != nil else { return }
        rest = nil
        tellRest()
        startAlarm()
        save(now: true)
    }

    // MARK: - 组内计时

    /// 计时动作按目标倒计时；有氧往上计时
    func startTiming() {
        guard let entry, let set else { return }
        stopRest()
        timing = Timing(set: set.id, start: Date(), target: entry.trackingMode == .duration ? set.values.seconds : 0)
        play(.start)
        startAlarm()
        save(now: true)
    }

    /// 写入实际用时并完成这一组
    func finishTiming(at date: Date = Date()) {
        guard let timing, let w = workout, let e = w.entryIndex(ofSet: timing.set), var values = w.set(timing.set)?.values else { return stopTiming() }
        let elapsed = max(1, Int(date.timeIntervalSince(timing.start)))
        values.seconds = timing.target > 0 ? min(elapsed, timing.target) : elapsed
        if let changed = workout?.setValues(values, forSet: timing.set, at: Date()) { submit(changed) }
        target = WatchTarget(entry: w.entries[e].id, set: timing.set)
        complete(at: date)
    }

    func stopTiming() {
        guard timing != nil else { return }
        timing = nil
        startAlarm()
    }

    // MARK: - 提醒

    /// 休息和组内倒计时共用：最后 3 秒各轻点一下，结束时明显震动
    private func startAlarm() {
        alarm?.cancel()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        guard let end = rest?.end ?? timing?.end else { return }
        alarm = Task { [weak self] in
            for left in [3.0, 2, 1, 0] {
                let at = end.addingTimeInterval(-left)
                let wait = at.timeIntervalSinceNow
                if wait < -1, left > 0 { continue }
                try? await Task.sleep(for: .seconds(max(0, wait)))
                guard !Task.isCancelled, let self else { return }
                // 醒来已经过了很久，说明之前被挂起，通知已经提醒过
                let onTime = Date().timeIntervalSince(at) < 1.5
                if left > 0 { if onTime { self.play(.click) } } else { self.ring(at: end, onTime: onTime) }
            }
        }
        if !health.isRunning { notify(at: end) }
    }

    private func ring(at end: Date, onTime: Bool) {
        if onTime { play(.notification) }
        if rest != nil {
            rest = nil
            save(now: true)
        } else if timing != nil {
            finishTiming(at: end)
        }
    }

    /// 没有训练会话时 App 放下手腕就会被挂起，改用本地通知提醒
    private func notify(at end: Date) {
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        let content = UNMutableNotificationContent()
        content.title = rest == nil ? tr("时间到") : tr("休息结束")
        content.body = entry.map { tr("\($0.displayName)，开始下一组吧") } ?? tr("开始下一组吧")
        content.sound = .default
        Task {
            let center = UNUserNotificationCenter.current()
            // 等一会儿再看：授权完成前会话还没启动
            try? await Task.sleep(for: .seconds(2))
            let wait = end.timeIntervalSinceNow
            guard !health.isRunning, wait > 1, end == rest?.end ?? timing?.end,
                  (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
        }
    }

    private func play(_ haptic: WKHapticType) { WKInterfaceDevice.current().play(haptic) }

    // MARK: - 结束

    /// 离最后一组已经很久，多半是忘了结束
    var forgottenEnd: Date? {
        guard let workout, let last = workout.lastDoneAt, last > workout.startedAt, Date().timeIntervalSince(last) > 30 * 60 else { return nil }
        return last
    }

    /// 先存进待同步目录，再写健康，最后发给手机。share 为空就是只保存；要发的由手机发，手表自己不联网
    func finish(at end: Date = Date(), share: WatchShare? = nil) {
        guard var done = workout else { return }
        shared = share.map { _ in Shared(id: done.id) }
        done.endedAt = max(end, done.startedAt)
        done.calories = health.calories
        done.heartRate = health.averageHeartRate
        let endedAt = done.endedAt ?? end
        if done.isFromPhone {
            store.hidePhoneWorkout(done.id)
            clear()
            Task {
                let saved = await health.finish(at: endedAt, id: done.id)
                store.submit(.finish(.init(endedAt: endedAt, calories: done.calories, heartRate: done.heartRate, healthKitID: saved ? done.id.uuidString : "", share: share)), for: done.id, soon: true)
                handedOver(done.id)
            }
        } else {
            done = done.pruned
            done.share = share
            store.keep(done, hold: true)
            clear()
            Task {
                let saved = await health.finish(at: endedAt, id: done.id)
                store.release(done.id, healthKitID: saved ? done.id.uuidString : "")
                handedOver(done.id)
            }
        }
        play(.success)
    }
    private func handedOver(_ id: UUID) { if shared?.id == id { shared?.isSubmitted = true } }

    /// 放弃在手表上开始的训练，手机上已经有的也删掉。做过几组的留 7 天
    func discard() {
        if var workout, let last = workout.lastDoneAt {
            (workout.endedAt, workout.isFromPhone) = (max(last, workout.startedAt), false)
            (workout.calories, workout.heartRate) = (health.calories, health.averageHeartRate)
            store.toss(workout.pruned)
        }
        if let workout, startedHere, store.canStart, workout.isFromPhone || store.wasOffered(workout.id) {
            store.hidePhoneWorkout(workout.id)
            store.submit(.discard, for: workout.id, soon: true)
        }
        leave()
    }

    /// 手表不再跟着手机的训练，手机上的不动
    func leave() {
        followUntil = .distantPast
        health.discard()
        clear()
    }

    private func clear() {
        alarm?.cancel()
        saveTask?.cancel()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        (workout, target, rest, timing, fixing) = (nil, nil, nil, nil, nil)
        isFinishing = false
        (startedHere, removed) = (false, [])
        LocalFiles.remove(Self.file)
    }

    // MARK: - 与手机的训练同步

    private func submit(_ sets: [WatchSet], soon: Bool = false) {
        guard let workout, workout.isFromPhone else { return }
        for set in sets {
            let key = workout.entryIndex(ofSet: set.id).map { workout.entries[$0].key } ?? ""
            store.submit(.update(set, exercise: key), for: workout.id, soon: soon)
        }
    }

    /// 手机的最新状态加上还没被处理的本地修改；跳过标记只在手表上有意义
    private func rebased(_ phone: WatchWorkout) -> WatchWorkout {
        var result = phone
        for edit in store.edits { result.apply(edit) }
        for i in result.entries.indices { result.entries[i].isSkipped = workout?.entry(result.entries[i].id)?.isSkipped ?? false }
        result.endedAt = nil
        return result
    }

    /// 手机上接下来要做的那一组。旧版手机不说，按刚做完的那组往后推
    private var phoneTarget: WatchTarget? {
        guard let workout else { return nil }
        if let entry = workout.entry(store.live?.next), let set = entry.pending { return WatchTarget(entry: entry.id, set: set.id) }
        return workout.lastDoneEntry.flatMap { workout.next(after: $0) }
    }

    private func phoneChanged() {
        guard let old = workout else {
            if Date() < followUntil { followPhone() }
            return
        }
        guard old.isFromPhone else { return handOver(old) }
        guard let phone = store.live?.workout, phone.id == old.id else {
            let isInvited = Date() < followUntil
            endedOnPhone(old)
            if isInvited { followPhone() }
            return
        }

        let new = rebased(phone)
        guard new != old else { return followRest() }
        workout = new
        // 正在计时的组在手机上打了勾或被删掉
        if let timing, new.set(timing.set)?.isDone != false { stopTiming() }
        // 正在改的组在手机上取消了勾或被删掉
        if let fixing, new.set(fixing)?.isDone != true { self.fixing = nil }
        // 手机上刚打的勾：跟着往下走，并开始休息
        let known = Set(old.doneSets.map(\.id))
        if let latest = new.doneSets.filter({ !known.contains($0.id) }).max(by: { ($0.doneAt ?? .distantPast) < ($1.doneAt ?? .distantPast) }),
           let e = new.entryIndex(ofSet: latest.id) {
            target = new.next(after: new.entries[e].id) ?? WatchTarget(entry: new.entries[e].id, set: nil)
            startRest(after: latest.id, at: latest.doneAt ?? Date())
        } else if timing == nil, new.entries.contains(where: { e in old.entry(e.id).map { $0.superset != e.superset } ?? false }) {
            // 手机上刚组成或拆开超级组：接下来做哪个跟着手机。拆开的，这次休息也不再问
            if new.supersets.count < old.supersets.count { declinedAt = Date() }
            if let next = phoneTarget { target = next }
        }
        // 手机上在这组前面插了一组热身：先做它
        if timing == nil, let now = target?.set, let e = new.entryIndex(ofSet: now), let first = new.entries[e].pending, first.id != now, old.set(first.id) == nil {
            target = WatchTarget(entry: new.entries[e].id, set: first.id)
        }
        let isValid = target?.set.map { new.set($0)?.isDone == false } ?? false
        if !isValid, timing == nil { target = new.next(after: target?.entry) ?? new.entries.last.map { WatchTarget(entry: $0.id, set: nil) } }
        followRest()
        save(now: true)
    }

    /// 手机上加减、跳过了休息，或者换了接下来的动作，手表也跟着。自己刚改的手机还没处理时先不看，免得跳回去
    private func followRest() {
        guard let live = store.live, let workout, isLive, !store.hasEdits(for: workout.id) else { return }
        let old = heard
        heard = (live.rest, live.next)
        if live.next != old.next, timing == nil, target?.entry != live.next, let entry = workout.entry(live.next), !entry.isSkipped, let set = entry.pending {
            target = WatchTarget(entry: entry.id, set: set.id)
            save(now: true)
        }
        guard live.rest != old.rest, timing == nil else { return }
        if let new = live.rest {
            guard new.end > Date(), rest != Rest(start: new.start, end: new.end) else { return }
            rest = Rest(start: new.start, end: new.end)
        } else {
            // 手机上跳过了同一次休息
            guard let rest, let was = old.rest, abs(was.start.timeIntervalSince(rest.start)) < 2 else { return }
            self.rest = nil
        }
        startAlarm()
        save(now: true)
    }

    /// 没连上手机，或者手机上有另一场没练完：说清楚现在记在哪。平时为空
    var offlineNote: String? {
        guard let workout else { return nil }
        if store.isOffline { return tr("先记在手表上，连上后传到手机") }
        if !workout.isFromPhone, store.canStart, let other = store.phoneWorkout, other.id != workout.id { return tr("手机上有另一场没练完，这场练完再传过去") }
        return nil
    }

    // MARK: 在手表上开始的

    /// 把现在的样子发给手机。手机不在旁边、手机太旧、手机上有别的训练时都不发，先记在手表上
    private func offer() {
        guard let workout, !workout.isFromPhone else { return }
        store.offer(start(workout))
        if store.wasOffered(workout.id) { health.mirror() }
    }
    private func start(_ workout: WatchWorkout) -> WatchStart {
        WatchStart(workout: workout, removed: removed, next: target?.entry, rest: rest.map { WatchRest(start: $0.start, end: $0.end) })
    }

    /// 手机收下了：从现在起和跟着手机练一样，编号都没变，正在做的组和休息也不动。
    /// 发出去以后又改过的，手机那份还没有，再发一遍
    private func handOver(_ old: WatchWorkout) {
        guard let phone = store.live?.workout, start(old).isCovered(by: phone) else { return offer() }
        workout = rebased(phone)
        removed = []
        heard = (store.live?.rest, store.live?.next)
        save(now: true)
    }

    private func endedOnPhone(_ old: WatchWorkout) {
        // 手机那边没有心率和热量，补给它；健康由手机写，手表不重复写
        store.submit(.finish(.init(endedAt: Date(), calories: health.calories, heartRate: health.averageHeartRate)), for: old.id, soon: true)
        leave()
        phoneEnded = true
        play(.stop)
    }

    // MARK: - 存盘

    private func save(now: Bool = false) {
        saveTask?.cancel()
        guard !now else { return write() }
        // 转表冠时变化很密，稍等再写
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { write() }
        }
    }

    private func write() {
        guard let workout else { return }
        LocalFiles.save(Saved(workout: workout, target: target, rest: rest, timing: timing, startedHere: startedHere, removed: removed.isEmpty ? nil : removed), to: Self.file)
        offer()
    }

    #if DEBUG
    func loadDemo(_ workout: WatchWorkout, resting: Bool) {
        self.workout = workout
        target = workout.next(after: workout.lastDoneEntry)
        if resting { rest = Rest(start: Date().addingTimeInterval(-20), end: Date().addingTimeInterval(70)) }
    }
    func loadDemo(fixing id: String?) { fixing = id }
    #endif
}
